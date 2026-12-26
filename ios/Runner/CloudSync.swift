import CloudKit
import Flutter
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// iCloud sync (lib/sync/cloud_sync.dart): what's kept the same on every
/// device with it on, as one CloudKit record per item, in a zone of the
/// user's private database. CKSyncEngine sends and fetches them, and hears
/// of changes by push; Sync now and coming back to the app ask iCloud too
/// (askICloud), as pushes don't always come.
///
/// Dart says what changed here ("save", "delete"); what changed elsewhere
/// waits in an inbox on disk until Dart has applied it ("takeInbox",
/// "ackInbox"), so none of it is lost if the app is killed meanwhile.
enum CloudSyncChannel {
  /// For the app delegate, to note in the log what iOS says of pushes.
  @MainActor static var sync: CloudSync?

  @MainActor static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "nekosurf/cloudsync", binaryMessenger: registrar.messenger())
    let sync = CloudSync { method, arguments in
      DispatchQueue.main.async { channel.invokeMethod(method, arguments: arguments) }
    }
    Self.sync = sync
    channel.setMethodCallHandler { call, result in
      let arguments = call.arguments
      Task {
        let answer: Any?
        do {
          answer = try await sync.handle(call.method, arguments)
        } catch {
          answer = FlutterError(
            code: CloudSync.code(of: error), message: error.localizedDescription,
            details: nil)
        }
        DispatchQueue.main.async { result(answer) }
      }
    }
  }
}

/// What CloudKit said of a saved file going up, kept from its per-record
/// callback for the one after all of them, which it calls after.
private final class SaveResult: @unchecked Sendable {
  var result: Result<CKRecord, Error>?
}

/// Where a saved file that came down was copied to, kept from its
/// per-record callback for the one after all of them.
private final class FetchResult: @unchecked Sendable {
  var result: Result<String?, Error>?
}

/// A change made on this device, waiting to be sent. A saved file's goes
/// in two: its record, with what it is and its thumbnail, at once; and its
/// file apart, in the files zone, after which the record goes again,
/// saying the file's there.
private struct Outgoing: Codable {
  var kind: String
  var key: String
  var data: String
  var modifiedAt: Double
  var media: String?
  var thumbnail: String?
  var version: Int
  /// The file's in iCloud, of this size.
  var fileBytes: Int64?
  /// The version of the record iCloud has, while the file's still to go.
  var sentVersion: Int?
}

/// A change made elsewhere (or something that happened to sync), waiting
/// for Dart.
private struct Incoming: Codable {
  var seq: Int
  var id: String?
  var deleted: Bool = false
  var kind: String?
  var key: String?
  var data: String?
  var modifiedAt: Double?
  var media: String?
  var thumbnail: String?
  /// A saved file's record without its file: how big the file is in the
  /// files zone, or nil while it's still going up from elsewhere.
  var fileBytes: Int64?
  /// Just the file of a saved file whose record came before, downloaded.
  var fileOnly: Bool?
  /// "zoneDeleted", "signedOut" or "signedIn", instead of a change.
  var event: String?

  var asMap: [String: Any] {
    var map: [String: Any] = ["seq": seq, "deleted": deleted]
    map["id"] = id
    map["kind"] = kind
    map["key"] = key
    map["data"] = data
    map["modifiedAt"] = modifiedAt
    map["media"] = media
    map["thumbnail"] = thumbnail
    map["fileBytes"] = fileBytes
    map["fileOnly"] = fileOnly
    map["event"] = event
    return map
  }
}

struct NotEntitled: LocalizedError {
  var errorDescription: String? { "This build of NekoSurf can't use iCloud." }
}

/// Time iOS gives to finish sending once the app is left; ended when it's
/// done, or when that time's up, as iOS would otherwise end the app.
@MainActor
private final class BackgroundTask {
  private var id: UIBackgroundTaskIdentifier = .invalid

  init(named name: String) {
    id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
      self?.end()
    }
  }

  var isRunning: Bool { id != .invalid }

  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}

final actor CloudSync: CKSyncEngineDelegate {
  static let containerID = "iCloud.com.wrngwrld.Chanyan"
  static let zoneID = CKRecordZone.ID(zoneName: "NekoSurf")
  static let recordType = "Item"
  /// Saved files, one record each: the engine doesn't fetch this zone, so
  /// a file comes down only when asked for, with its progress.
  static let filesZoneID = CKRecordZone.ID(zoneName: "NekoSurfFiles")
  static let fileRecordType = "File"
  private static let zones = [zoneID, filesZoneID]

  private let notify: @Sendable (String, Any?) -> Void
  private var engine: CKSyncEngine?

  private var outbox: [String: Outgoing] = [:]
  private var inFlight: [String: Int] = [:]
  private var serverRecords: [String: Data] = [:]
  private var inbox: [Incoming] = []
  private var nextVersion = 0

  private var busy = 0
  /// Since when what's fetched waits in the inbox, the engine still
  /// fetching (see holdingInbox).
  private var holdingSince: Date?
  private var fetching = 0
  private var problem: String?
  /// What iCloud said, when it took a change from here but wouldn't save
  /// it (problem "failed"), and which changes those are, till they're
  /// saved or no longer to be.
  private var lastError: String?
  private var refusedIDs = Set<String>()

  init(notify: @escaping @Sendable (String, Any?) -> Void) {
    self.notify = notify
  }

  /// Whether this build is signed to use the iCloud container: App Store
  /// and TestFlight builds are. Others aren't, and CloudKit would crash the
  /// app there, at launch (offerCloudSyncOnLaunch asks if iCloud's
  /// available): sideloaded ones, re-signed with a profile of their own,
  /// and the unsigned IPA from GitHub run in LiveContainer, which has no
  /// profile at all (#92). So both what the app was signed with and, when
  /// there's one, the profile allowing it must name the container.
  static let entitled: Bool = {
    #if targetEnvironment(simulator)
      return true
    #else
      guard let signed = signedEntitlements(), allowsContainer(signed) else { return false }
      guard
        let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
      else { return true }
      guard let data = try? Data(contentsOf: url),
        let text = String(data: data, encoding: .isoLatin1),
        let start = text.range(of: "<?xml"),
        let end = text.range(of: "</plist>"),
        let plist = plist(Data(text[start.lowerBound..<end.upperBound].utf8)),
        let allowed = plist["Entitlements"] as? [String: Any]
      else { return false }
      return allowsContainer(allowed)
    #endif
  }()

  private static func allowsContainer(_ entitlements: [String: Any]) -> Bool {
    func list(_ key: String) -> [String] {
      if let many = entitlements[key] as? [String] { return many }
      if let one = entitlements[key] as? String { return [one] }
      return []
    }
    let services = list("com.apple.developer.icloud-services")
    let containers = list("com.apple.developer.icloud-container-identifiers")
    return (services.contains("CloudKit") || services.contains("*"))
      && (containers.contains(containerID) || containers.contains("*"))
  }

  private static func plist(_ data: Data) -> [String: Any]? {
    try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
  }

  /// The entitlements in the app's own code signature (what `codesign -d
  /// --entitlements` shows), or nil if it has none.
  static func signedEntitlements() -> [String: Any]? {
    guard let url = Bundle.main.executableURL,
      let data = try? Data(contentsOf: url, options: .alwaysMapped)
    else { return nil }
    return entitlements(inMachO: data)
  }

  static func entitlements(inMachO data: Data) -> [String: Any]? {
    func u32(_ at: Int, big: Bool) -> UInt32? {
      guard at >= 0, at + 4 <= data.count else { return nil }
      let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }
      return big ? UInt32(bigEndian: value) : UInt32(littleEndian: value)
    }
    var base = 0
    // A universal binary: the arm64 slice.
    if u32(0, big: true) == 0xcafe_babe, let count = u32(4, big: true) {
      base = -1
      for slice in 0..<Int(min(count, 16)) {
        let entry = 8 + slice * 20
        if u32(entry, big: true) == 0x0100_000c, let offset = u32(entry + 8, big: true) {
          base = Int(offset)
          break
        }
      }
      if base < 0 { return nil }
    }
    guard u32(base, big: false) == 0xfeed_facf, let commands = u32(base + 16, big: false)
    else { return nil }
    var command = base + 32
    for _ in 0..<min(commands, 512) {
      guard let kind = u32(command, big: false), let size = u32(command + 4, big: false),
        size >= 8
      else { return nil }
      if kind == 0x1d {  // LC_CODE_SIGNATURE
        guard let offset = u32(command + 8, big: false) else { return nil }
        let blob = base + Int(offset)
        guard u32(blob, big: true) == 0xfade_0cc0, let count = u32(blob + 8, big: true)
        else { return nil }
        for index in 0..<Int(min(count, 64)) {
          guard let at = u32(blob + 12 + index * 8 + 4, big: true) else { return nil }
          let entry = blob + Int(at)
          guard u32(entry, big: true) == 0xfade_7171, let length = u32(entry + 4, big: true),
            length >= 8, entry + Int(length) <= data.count
          else { continue }
          return plist(data.subdata(in: (entry + 8)..<(entry + Int(length))))
        }
        return nil
      }
      command += Int(size)
    }
    return nil
  }

  /// Which push service the build is signed for: "production" for
  /// TestFlight and the App Store, which is where iCloud's Production
  /// environment sends; "development" from Xcode; "none" without.
  static let pushEnvironment: String = {
    #if targetEnvironment(simulator)
      return "simulator"
    #else
      return signedEntitlements()?["aps-environment"] as? String ?? "none"
    #endif
  }()

  /// What iOS last said of registering for pushes, for the log's head.
  private var pushRegistration = "not asked yet"

  /// iOS registered the app for pushes, or couldn't ([error]).
  func registeredForPushes(_ error: Error?) {
    pushRegistration = error.map { "failed: \(Self.describe($0))" } ?? "registered"
    log("Pushes: \(pushRegistration)")
  }

  /// A push came, from iCloud if [fromICloud].
  func pushCame(fromICloud: Bool) {
    log(fromICloud ? "Push from iCloud" : "Push, not from iCloud")
  }

  private lazy var container = CKContainer(identifier: Self.containerID)

  /// An operation group for a send or fetch the app starts itself, to run
  /// at once. CloudKit's default lets iOS hold it back and throttle it as it
  /// likes (and pause it in Low Power Mode): a 3 MB video took a minute.
  private static func soon(_ name: String) -> CKOperationGroup {
    let group = CKOperationGroup()
    group.name = name
    group.defaultConfiguration.qualityOfService = .userInitiated
    return group
  }

  /// Sends what's waiting, at once (see soon). Records that weren't saved
  /// are handled one by one in sent(), so CloudKit's "partial failure" for
  /// them isn't the send failing.
  private static func send(_ engine: CKSyncEngine, _ name: String) async throws {
    do {
      try await engine.sendChanges(CKSyncEngine.SendChangesOptions(operationGroup: soon(name)))
    } catch let error as CKError where error.code == .partialFailure {
      return
    }
  }

  private static func fetchSoon(_ name: String) -> CKSyncEngine.FetchChangesOptions {
    CKSyncEngine.FetchChangesOptions(scope: .allExcluding([filesZoneID]), operationGroup: soon(name))
  }

  /// Errors CKSyncEngine sends the change again after, by itself.
  static func retriedByEngine(_ code: CKError.Code) -> Bool {
    switch code {
    case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited,
      .zoneBusy, .notAuthenticated, .operationCancelled, .accountTemporarilyUnavailable:
      return true
    default:
      return false
    }
  }

  static func code(of error: Error) -> String {
    if error is NotEntitled { return "notEntitled" }
    switch (error as? CKError)?.code {
    case .notAuthenticated: return "noAccount"
    case .quotaExceeded: return "quotaExceeded"
    case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited,
      .zoneBusy:
      return "offline"
    default: return "failed"
    }
  }

  // MARK: Calls from Dart

  func handle(_ method: String, _ arguments: Any?) async throws -> Any? {
    do {
      return try await perform(method, arguments)
    } catch {
      log("\(method) failed: \(Self.describe(error))")
      throw error
    }
  }

  private func perform(_ method: String, _ arguments: Any?) async throws -> Any? {
    switch method {
    case "available":
      return await available()
    case "start":
      try start()
      return nil
    case "stop":
      let delete = (arguments as? [String: Any])?["delete"] as? Bool ?? false
      log(delete ? "Turned off, deleting NekoSurf's data from iCloud" : "Turned off")
      if delete { try await deleteZone() }
      reset(keepingInbox: false)
      return nil
    case "deleteCloud":
      log("Deleting NekoSurf's data from iCloud")
      try await deleteZone()
      return nil
    case "hasCloudData":
      return await hasCloudData()
    case "save":
      save(arguments as? [[String: Any]] ?? [])
      return nil
    case "delete":
      delete(arguments as? [String] ?? [])
      return nil
    case "fetch":
      // The engine's first, as when joining, so asking iCloud after finds
      // what it brought in already here. All of it is there for Dart after,
      // at once, even if the engine hasn't said it's done.
      defer { releaseInbox() }
      try await engineOrThrow().fetchChanges(Self.fetchSoon("Fetch"))
      try await askICloud()
      return nil
    case "download":
      _ = try engineOrThrow()
      return try await queueDownloads(arguments as? [String] ?? [])
    case "cloudIds":
      _ = try engineOrThrow()
      return try await cloudIDs()
    case "addPreviews":
      _ = try engineOrThrow()
      return try await addPreviews(arguments as? [[String: Any]] ?? [])
    case "send":
      // What failed before goes again too ("Sync now").
      let engine = try engineOrThrow()
      uploadAfter = nil
      downloadAfter = nil
      downloadNext()
      requeueOutbox(engine, includingRefused: true)
      log("Sync now: \(waitingSummary(engine))")
      try await Self.send(engine, "Sync now")
      return nil
    case "flush":
      await flush()
      return nil
    case "takeInbox":
      return holdingInbox ? [] : inbox.map(\.asMap)
    case "ackInbox":
      let seq = arguments as? Int ?? -1
      let applied = inbox.filter { $0.seq <= seq }.count
      ack(upTo: seq)
      if applied > 0 { log("Applied \(applied) from elsewhere") }
      return nil
    case "note":
      // From Dart, as what it couldn't apply.
      if let message = arguments as? String { log(message) }
      return nil
    case "status":
      return status()
    case "log":
      return logText()
    default:
      return FlutterMethodNotImplemented
    }
  }

  private func available() async -> [String: Any] {
    guard Self.entitled else { return ["entitled": false, "account": "none"] }
    let account: String
    switch try? await container.accountStatus() {
    case .available: account = "available"
    case .noAccount: account = "noAccount"
    case .restricted: account = "restricted"
    case .temporarilyUnavailable: account = "temporarilyUnavailable"
    default: account = "unknown"
    }
    return ["entitled": true, "account": account]
  }

  private func engineOrThrow() throws -> CKSyncEngine {
    if let engine { return engine }
    try start()
    return engine!
  }

  private func start() throws {
    guard Self.entitled else { throw NotEntitled() }
    if engine != nil { return }
    load()
    var state: CKSyncEngine.State.Serialization?
    if let data = try? Data(contentsOf: Self.file("state.json")) {
      state = try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }
    let engine = CKSyncEngine(
      CKSyncEngine.Configuration(
        database: container.privateCloudDatabase, stateSerialization: state, delegate: self))
    self.engine = engine
    if state == nil {
      engine.state.add(pendingDatabaseChanges: Self.zones.map { .saveZone(CKRecordZone(zoneID: $0)) })
    } else if !UserDefaults.standard.bool(forKey: Self.filesZoneKey) {
      // Started before saved files had a zone of their own.
      engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.filesZoneID))])
    }
    // Whatever's waiting to go, in case it was dropped (see sent).
    resumeUploads()
    requeueOutbox(engine)
    log("Started, \(state == nil ? "new" : "from saved state"); \(waitingSummary(engine))")
    DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
    downloadNext()
  }

  /// Whether the files zone was made, for the account sync is on with.
  private static let filesZoneKey = "cloudSync.filesZone"

  /// Adds what's in the outbox to what [engine] is to send, where it's not,
  /// and isn't on its way already, or in iCloud as it is, its file still to
  /// go up; saved files go to uploadNext.
  private func requeueOutbox(_ engine: CKSyncEngine, includingRefused: Bool = false) {
    let pending = Set(engine.state.pendingRecordZoneChanges)
    let missing = outbox.filter { inFlight[$0.key] == nil && $0.value.sentVersion != $0.value.version }
      .map { CKSyncEngine.PendingRecordZoneChange.saveRecord(Self.recordID($0.key)) }
      .filter { !pending.contains($0) }
    engine.state.add(pendingRecordZoneChanges: missing)
    uploadNext(includingRefused: includingRefused)
  }

  /// Whether [id] is a saved file's change whose file isn't in iCloud yet.
  private func needsUpload(_ id: String) -> Bool {
    guard let item = outbox[id] else { return false }
    return item.media != nil && item.fileBytes == nil
  }

  /// Forgets everything about syncing on this device: the engine, what was
  /// waiting to go, and (unless [keepingInbox]) what came in.
  private func reset(keepingInbox: Bool) {
    log("Reset: \(outbox.count) waiting to go dropped")
    for upload in uploads.values { upload.operation.cancel() }
    uploads = [:]
    uploadAfter = nil
    uploadTimer?.cancel()
    download?.operation.cancel()
    download = nil
    downloads = []
    downloadAfter = nil
    downloadTimer?.cancel()
    UserDefaults.standard.removeObject(forKey: Self.filesZoneKey)
    engine = nil
    // The old engine's events are ignored from now, its "did" ones too.
    busy = 0
    outbox = [:]
    inFlight = [:]
    deleteAfter = []
    serverRecords = [:]
    problem = nil
    lastError = nil
    refusedIDs = []
    askedToken = nil
    longUploads = [:]
    resumingUploads = false
    for name in ["state.json", "outbox.json", "records.plist", "asked-token", "uploads.json"] {
      try? FileManager.default.removeItem(at: Self.file(name))
    }
    if !keepingInbox {
      inbox = []
      try? FileManager.default.removeItem(at: Self.file("inbox.json"))
      try? FileManager.default.removeItem(at: Self.file("incoming"))
    }
    sendStatus()
  }

  private func deleteZone() async throws {
    guard Self.entitled else { throw NotEntitled() }
    // The files first: once the other's gone, other devices turn off.
    for zone in Self.zones.reversed() {
      do {
        _ = try await container.privateCloudDatabase.deleteRecordZone(withID: zone)
      } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
        // Nothing there.
      }
    }
  }

  /// Lists the zones rather than asking for ours by name: asked for by
  /// name, a zone that isn't there is an error, which CloudKit's logs count
  /// for every launch of everyone with sync off.
  private func hasCloudData() async -> Bool? {
    guard Self.entitled else { return false }
    do {
      let zones = try await container.privateCloudDatabase.allRecordZones()
      return zones.contains { $0.zoneID == Self.zoneID }
    } catch {
      return nil
    }
  }

  private func save(_ items: [[String: Any]]) {
    guard let engine = try? engineOrThrow() else { return }
    var changes: [CKSyncEngine.PendingRecordZoneChange] = []
    for item in items {
      guard let id = item["id"] as? String, let kind = item["kind"] as? String,
        let key = item["key"] as? String, let data = item["data"] as? String
      else { continue }
      nextVersion += 1
      outbox[id] = Outgoing(
        kind: kind, key: key, data: data,
        modifiedAt: (item["modifiedAt"] as? NSNumber)?.doubleValue
          ?? Date().timeIntervalSince1970 * 1000,
        media: item["media"] as? String, thumbnail: item["thumbnail"] as? String,
        version: nextVersion)
      changes.append(.saveRecord(Self.recordID(id)))
    }
    persistOutbox()
    // Removed and back before it went: kept, as delete takes back a save.
    engine.state.remove(
      pendingRecordZoneChanges: changes.compactMap {
        if case .saveRecord(let id) = $0 { return .deleteRecord(id) }
        return nil
      })
    engine.state.add(pendingRecordZoneChanges: changes)
    log("Changed here: \(Self.kinds(items.compactMap { $0["id"] as? String }))")
    sendStatus()
    if !changes.isEmpty { sendSoon() }
    uploadNext()
  }

  private func delete(_ ids: [String]) {
    guard let engine = try? engineOrThrow() else { return }
    for id in ids {
      // Finished anyway, it's deleted after (see finishUpload).
      uploads[id]?.operation.cancel()
    }
    if let going = download, ids.contains(going.id) {
      // Not to be tried again (see finishDownload).
      going.operation.cancel()
      download = nil
    }
    downloads.removeAll { ids.contains($0) }
    for id in ids { outbox[id] = nil }
    persistOutbox()
    let recordIDs = ids.map(Self.recordID)
    engine.state.remove(pendingRecordZoneChanges: recordIDs.map { .saveRecord($0) })
    engine.state.add(pendingRecordZoneChanges: recordIDs.map { .deleteRecord($0) })
    // A saved file's file, if it went up apart.
    engine.state.add(
      pendingRecordZoneChanges: ids.filter { Self.kind(of: $0) == "saved" }
        .map { .deleteRecord(Self.fileRecordID($0)) })
    log("Removed here: \(Self.kinds(ids))")
    sendStatus()
    sendSoon()
    downloadNext()
  }

  private var sendAsked = false

  /// Sends what changed here at once, rather than when the engine's own
  /// schedule gets to it; changes made in the meantime go with it, and
  /// those made while it's on its way, after it.
  private func sendSoon() {
    guard let engine, !sendAsked else { return }
    sendAsked = true
    Task {
      sendAsked = false
      guard engine === self.engine else { return }
      do {
        try await Self.send(engine, "Changed here")
      } catch {
        log("Sending what changed here stopped: \(Self.describe(error))")
      }
    }
  }

  /// Sends what's waiting, with the time iOS gives an app that's just been
  /// left.
  private func flush() async {
    guard let engine else { return }
    let changes = !engine.state.pendingRecordZoneChanges.isEmpty
    // Every saved file that's waiting goes up now, long-lived, so all go on
    // once the app's suspended: one at a time, the next wouldn't start
    // till it was back.
    uploadNext(all: true)
    guard changes || !uploads.isEmpty else { return }
    let task = await MainActor.run { BackgroundTask(named: "iCloud sync") }
    log("App left: sending what's waiting; \(waitingSummary(engine))")
    if changes {
      do {
        try await Self.send(engine, "App left")
      } catch {
        log("Sending on leaving stopped: \(Self.describe(error))")
      }
    }
    // Saved files go on after, long-lived; while iOS lets the app run,
    // about half a minute, it waits for them, so their records can say
    // they're there.
    let until = Date().addingTimeInterval(25)
    while !uploads.isEmpty, Date() < until, await MainActor.run(body: { task.isRunning }) {
      try? await Task.sleep(for: .milliseconds(500))
    }
    await MainActor.run { task.end() }
  }

  private func ack(upTo seq: Int) {
    let done = inbox.filter { $0.seq <= seq }
    inbox.removeAll { $0.seq <= seq }
    persistInbox()
    // What Dart didn't move into place isn't needed any more.
    for item in done {
      for path in [item.media, item.thumbnail].compactMap({ $0 }) {
        try? FileManager.default.removeItem(atPath: path)
      }
    }
  }

  private func status() -> [String: Any] {
    let files = outbox.keys.filter(needsUpload)
    var map: [String: Any] = [
      "syncing": busy > 0 || !uploads.isEmpty || download != nil,
      // What changed here and iCloud hasn't confirmed yet: the outbox, as
      // the engine drops what failed and start() or "send" adds it back.
      "pending": outbox.count,
      "pendingMedia": files.count,
      // Which saved files aren't in iCloud yet, for the Saved tab.
      "pendingFileKeys": files.compactMap { outbox[$0]?.key },
      // And which are coming down.
      "downloadIds": downloads,
    ]
    map["problem"] = problem
    map["error"] = lastError
    if let (id, upload) = firstUpload {
      map["uploadProgress"] = upload.progress
      map["uploadBytes"] = upload.bytes
      map["uploadKey"] = outbox[id]?.key
    }
    // How far each is, for the Saved tab.
    var going: [String: Double] = [:]
    for (id, upload) in uploads {
      if let key = outbox[id]?.key { going[key] = upload.progress }
    }
    map["uploadProgresses"] = going
    if let download {
      map["downloadId"] = download.id
      map["downloadProgress"] = downloadProgress
    }
    let last = UserDefaults.standard.double(forKey: "cloudSync.lastSynced")
    if last > 0 { map["lastSynced"] = last }
    return map
  }

  private func sendStatus() {
    notify("status", status())
  }

  // MARK: CKSyncEngineDelegate

  func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
    guard syncEngine === engine else { return }
    switch event {
    case .stateUpdate(let event):
      if let data = try? JSONEncoder().encode(event.stateSerialization) {
        try? data.write(to: Self.file("state.json"), options: .atomic)
      }
    case .accountChange(let event):
      switch event.changeType {
      case .signIn:
        log("Account: signed in")
        // The engine starts over, dropping what it was to send: the zones,
        // and what's waiting, go again.
        syncEngine.state.add(
          pendingDatabaseChanges: Self.zones.map { .saveZone(CKRecordZone(zoneID: $0)) })
        requeueOutbox(syncEngine)
        receive([Incoming(seq: 0, event: "signedIn")])
      case .signOut, .switchAccounts:
        log("Account: signed out or switched")
        reset(keepingInbox: true)
        receive([Incoming(seq: 0, event: "signedOut")])
      @unknown default:
        break
      }
    case .fetchedDatabaseChanges(let event):
      // The files zone's changes aren't fetched (see nextFetchChangesOptions).
      let changed = event.modifications.filter { $0.zoneID != Self.filesZoneID }
      if !changed.isEmpty || !event.deletions.isEmpty {
        log("Zones changed: \(changed.count), deleted: \(event.deletions.count)")
      }
      if event.modifications.contains(where: { $0.zoneID == Self.filesZoneID }) {
        // A saved file went up, or went: placeholders' files may be there,
        // before their records say so.
        notify("filesChanged", nil)
      }
      if event.deletions.contains(where: { $0.zoneID == Self.zoneID }) {
        reset(keepingInbox: true)
        receive([Incoming(seq: 0, event: "zoneDeleted")])
      }
    case .fetchedRecordZoneChanges(let event):
      fetched(event, engine: syncEngine)
    case .sentRecordZoneChanges(let event):
      sent(event, engine: syncEngine)
    case .sentDatabaseChanges(let event):
      for zone in event.savedZones {
        log("Zone saved: \(zone.zoneID.zoneName)")
        if zone.zoneID == Self.filesZoneID {
          UserDefaults.standard.set(true, forKey: Self.filesZoneKey)
          uploadNext()
        }
      }
      for failure in event.failedZoneSaves {
        log("Zone save failed: \(Self.describe(failure.error))")
      }
    case .willFetchChanges, .willSendChanges:
      busy += 1
      if case .willFetchChanges = event { holdInbox() }
      if case .willSendChanges(let will) = event, let engine {
        let why = will.context.reason == .manual ? "asked" : "on the engine's schedule"
        log("Sending (\(why)); \(waitingSummary(engine))")
      }
      sendStatus()
    case .didFetchChanges, .didSendChanges:
      busy = max(0, busy - 1)
      if case .didFetchChanges = event {
        fetching = max(0, fetching - 1)
        if fetching == 0 { releaseInbox() }
      }
      if case .didSendChanges = event { log("Sending done; \(outbox.count) not in iCloud yet") }
      UserDefaults.standard.set(
        Date().timeIntervalSince1970 * 1000, forKey: "cloudSync.lastSynced")
      sendStatus()
    default:
      break
    }
  }

  /// The files zone is left out: its files come down when asked for (see
  /// downloadNext).
  func nextFetchChangesOptions(
    _ context: CKSyncEngine.FetchChangesContext, syncEngine: CKSyncEngine
  ) async -> CKSyncEngine.FetchChangesOptions {
    var options = context.options
    options.scope = .allExcluding([Self.filesZoneID])
    return options
  }

  func nextRecordZoneChangeBatch(
    _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
  ) async -> CKSyncEngine.RecordZoneChangeBatch? {
    // Saved files' files go up apart (see uploadNext), their records with
    // the rest: a batch's records are saved once all its files are up, so a
    // bookmark waited behind a video.
    let batch = syncEngine.state.pendingRecordZoneChanges.filter {
      context.options.scope.contains($0)
    }
    if !batch.isEmpty {
      log("Batch: up to 250 of \(batch.count) change(s)")
    }
    // A batch takes up to 250 of them: each record is built as it's taken,
    // not all that are waiting, for every batch.
    return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: batch) { recordID in
      await self.batchRecord(for: recordID, engine: syncEngine)
    }
  }

  /// The record [recordID] is to be sent as; nil, and no longer waiting to
  /// go, if it's not to be sent any more.
  private func batchRecord(for recordID: CKRecord.ID, engine: CKSyncEngine) -> CKRecord? {
    if let record = record(for: recordID.recordName) { return record }
    log("Not sent, no longer to be: \(Self.tag(recordID.recordName))")
    engine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
    return nil
  }

  /// The record [id] is to be sent as, or nil if it's no longer to be sent
  /// (it's not saved here any more, or its saved file is gone).
  private func record(for id: String) -> CKRecord? {
    guard let item = outbox[id] else { return nil }
    let fileManager = FileManager.default
    if needsUpload(id), let media = item.media, !fileManager.fileExists(atPath: media) {
      outbox[id] = nil
      persistOutbox()
      return nil
    }
    let known = serverRecords[id].flatMap(Self.decodeRecord)
    let record = known ?? CKRecord(recordType: Self.recordType, recordID: Self.recordID(id))
    record["kind"] = item.kind
    record["key"] = item.key
    record["data"] = item.data
    record["modifiedAt"] = Date(timeIntervalSince1970: item.modifiedAt / 1000)
    if item.media != nil {
      // Its file is in the files zone, once it's there; a record from
      // before then kept it here, which goes.
      record["media"] = nil
      record["file"] = item.fileBytes.map { NSNumber(value: $0) }
    }
    // Its record goes again once its file is up, saying so: the thumbnail
    // that went with it the first time stays, as only what's set here is
    // saved.
    let thumbnailThere = known != nil && item.sentVersion != nil
    if !thumbnailThere {
      // A picture has none of its own: a small copy goes, so it shows on
      // other devices, at its shape, till it's come down.
      let thumbnail =
        item.thumbnail
        ?? (item.kind == "saved" ? item.media.flatMap { Self.preview(of: $0, for: id) } : nil)
      record["thumbnail"] = thumbnail.flatMap {
        fileManager.fileExists(atPath: $0) ? CKAsset(fileURL: URL(fileURLWithPath: $0)) : nil
      }
    }
    inFlight[id] = item.version
    return record
  }

  private func fetched(_ event: CKSyncEngine.Event.FetchedRecordZoneChanges, engine: CKSyncEngine) {
    let pending = pendingIDs(engine)
    var received: [Incoming] = []
    // What was sent from here, or brought in by asking iCloud, as it is.
    var here = 0
    // Changed here too, but later there.
    var newerThere = 0
    for modification in event.modifications {
      let record = modification.record
      let id = record.recordID.recordName
      if Self.haveAsNew(serverRecords[id], record) {
        here += 1
        continue
      }
      serverRecords[id] = Self.encodeSystemFields(record)
      if pending.contains(id) {
        guard takeOver(record, engine: engine) else { continue }
        newerThere += 1
      }
      received.append(Self.incoming(record))
    }
    for deletion in event.deletions {
      let id = deletion.recordID.recordName
      let knownHere = serverRecords.removeValue(forKey: id) != nil
      if pending.contains(id),
        !takeDeletion(deletion.recordID, knownHere: knownHere, engine: engine)
      {
        continue
      }
      received.append(Incoming(seq: 0, id: id, deleted: true))
    }
    let kept = event.modifications.count + event.deletions.count - received.count - here
    log(
      "Fetched: \(event.modifications.count) changed, \(event.deletions.count) deleted"
        + (here > 0 ? ", \(here) already here" : "")
        + (kept > 0 ? ", \(kept) changed here since, kept" : "")
        + (newerThere > 0 ? ", \(newerThere) changed later there, taken" : "")
        + (received.isEmpty ? "" : "; \(Self.kinds(received.compactMap(\.id)))"))
    // In the inbox before it's noted as here: if the app is ended between,
    // it comes in twice rather than not at all.
    receive(received)
    persistRecords()
  }

  /// What's waiting to go from here of [id], for SyncRules: nil if
  /// nothing is, or only its deletion.
  private func mine(_ id: String) -> SyncRules.Mine? {
    guard let item = outbox[id] else { return nil }
    return SyncRules.Mine(
      modifiedAt: item.modifiedAt, hasFile: item.media != nil, onItsWay: inFlight[id] != nil)
  }

  /// When [record] says it was changed, in milliseconds since 1970.
  private static func changedAt(_ record: CKRecord) -> Double? {
    (record["modifiedAt"] as? Date).map { $0.timeIntervalSince1970 * 1000 }
  }

  /// Whether [record], from iCloud, of an item changed here too, is to be
  /// taken here, in place of what's waiting to go (see SyncRules.onChange).
  private func takeOver(_ record: CKRecord, engine: CKSyncEngine) -> Bool {
    let id = record.recordID.recordName
    let theirs = Self.changedAt(record)
    switch SyncRules.onChange(theirs: theirs, mine: mine(id)) {
    case .keepMine:
      return false
    case .takeTheirs:
      outbox[id] = nil
      engine.state.remove(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
    case .takeTheirsAndSendItAgain:
      // What's on its way lands over it: it goes again after (see sent).
      if let kind = record["kind"] as? String, let key = record["key"] as? String,
        let data = record["data"] as? String, let theirs
      {
        nextVersion += 1
        outbox[id] = Outgoing(
          kind: kind, key: key, data: data, modifiedAt: theirs, version: nextVersion)
      }
    }
    persistOutbox()
    return true
  }

  /// Items deleted elsewhere while what changed here was on its way, to be
  /// deleted again once it's landed (see sent).
  private var deleteAfter = Set<String>()

  /// Whether the deletion of [recordID] elsewhere, of an item changed here
  /// too, is to be taken here (see SyncRules.onDeletion).
  private func takeDeletion(_ recordID: CKRecord.ID, knownHere: Bool, engine: CKSyncEngine)
    -> Bool
  {
    let id = recordID.recordName
    switch SyncRules.onDeletion(knownHere: knownHere, mine: mine(id)) {
    case .keepMine:
      return false
    case .delete:
      engine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
    case .deleteAfterMine:
      deleteAfter.insert(id)
    }
    if outbox[id]?.media != nil {
      // A saved file's, its file still going up: that stops, and what of
      // it is there goes (see finishUpload too), as for one deleted here.
      uploads[id]?.operation.cancel()
      engine.state.add(pendingRecordZoneChanges: [.deleteRecord(Self.fileRecordID(id))])
    }
    if outbox.removeValue(forKey: id) != nil { persistOutbox() }
    return true
  }

  /// What's changed here and not sent yet, which wins over what comes in
  /// unless that changed later (see takeOver), saved files waiting to go up
  /// too.
  private func pendingIDs(_ engine: CKSyncEngine) -> Set<String> {
    var pending = Set(
      engine.state.pendingRecordZoneChanges.map { change -> String in
        switch change {
        case .saveRecord(let id), .deleteRecord(let id): return id.recordName
        @unknown default: return ""
        }
      })
    pending.formUnion(outbox.keys.filter(needsUpload))
    return pending
  }

  private static func incoming(_ record: CKRecord) -> Incoming {
    Incoming(
      seq: 0, id: record.recordID.recordName, kind: record["kind"] as? String,
      key: record["key"] as? String, data: record["data"] as? String,
      modifiedAt: (record["modifiedAt"] as? Date).map { $0.timeIntervalSince1970 * 1000 },
      // Saved with an older NekoSurf: its file's in the record.
      media: keep(record["media"] as? CKAsset),
      thumbnail: keep(record["thumbnail"] as? CKAsset),
      fileBytes: (record["file"] as? NSNumber)?.int64Value)
  }

  /// Whether [known], a record's system fields as kept here, are of
  /// [record]'s version or a later one: a fetch that began before a save
  /// from here, or before asking iCloud, can end after it.
  private static func haveAsNew(_ known: Data?, _ record: CKRecord) -> Bool {
    guard let known, let have = decodeRecord(known) else { return false }
    if let tag = record.recordChangeTag, have.recordChangeTag == tag { return true }
    guard let haveDate = have.modificationDate, let date = record.modificationDate else {
      return false
    }
    return haveDate > date
  }

  // MARK: Asking iCloud

  /// The ids of every record in the zone, from iCloud, with what's on its
  /// way there: for Dart to send what iCloud doesn't have. Nil if there's
  /// no zone, as when its data was deleted from iCloud.
  private func cloudIDs() async throws -> [String]? {
    var ids: [String] = []
    var token: CKServerChangeToken?
    while true {
      let since = token
      let page: (
        modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, Error>],
        deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken,
        moreComing: Bool
      )
      do {
        page = try await container.privateCloudDatabase.configuredWith(
          group: Self.soon("What's in iCloud")
        ) { try await $0.recordZoneChanges(inZoneWith: Self.zoneID, since: since, desiredKeys: []) }
      } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
        return nil
      }
      for (recordID, result) in page.modificationResultsByID {
        if case .success = result { ids.append(recordID.recordName) }
      }
      token = page.changeToken
      if !page.moreComing { break }
    }
    log("Looked at what's in iCloud: \(ids.count) there")
    return ids + outbox.keys
  }

  /// How far askICloud got through the zone's changes.
  private var askedToken: CKServerChangeToken?
  private var askedTokenLoaded = false
  private var asking: Task<Void, Error>?

  /// Asks iCloud what changed in the zone since it last did, and brings in
  /// what isn't here yet. The engine's fetchChanges asks iCloud nothing
  /// unless a push said something changed, and pushes don't always come:
  /// Sync now on one iPhone found nothing of what another had just saved,
  /// minutes after. Looks at the records' system fields only, and fetches
  /// whole only those that aren't here as they are, so a video the engine
  /// brought in already isn't downloaded again.
  private func askICloud() async throws {
    if let asking { return try await asking.value }
    let task = Task { try await self.ask() }
    asking = task
    defer { asking = nil }
    try await task.value
  }

  private func ask() async throws {
    guard let engine else { return }
    if !askedTokenLoaded {
      askedTokenLoaded = true
      askedToken = (try? Data(contentsOf: Self.file("asked-token"))).flatMap {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
      }
    }
    let first = askedToken == nil
    var changed = 0
    var deleted = 0
    var brought: [String] = []
    var expired = false
    while true {
      let since = askedToken
      let page: (
        modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, Error>],
        deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken,
        moreComing: Bool
      )
      do {
        page = try await container.privateCloudDatabase.configuredWith(group: Self.soon("Ask iCloud")) {
          try await $0.recordZoneChanges(inZoneWith: Self.zoneID, since: since, desiredKeys: [])
        }
      } catch let error as CKError where error.code == .changeTokenExpired && !expired {
        // From the start again, as when first asked.
        expired = true
        askedToken = nil
        continue
      } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
        // Not made yet, or deleted elsewhere: the engine sees to both.
        log("Asked iCloud: no NekoSurf data there")
        return
      }
      // Turned off, or started over, meanwhile.
      guard engine === self.engine else { return }
      var wanted: [CKRecord.ID] = []
      let changedHere = pendingIDs(engine)
      for (recordID, result) in page.modificationResultsByID {
        guard case .success(let modification) = result else { continue }
        changed += 1
        let id = recordID.recordName
        if Self.haveAsNew(serverRecords[id], modification.record) { continue }
        if changedHere.contains(id) {
          serverRecords[id] = Self.encodeSystemFields(modification.record)
        }
        // Changed here too, it's fetched whole to see which is newer.
        wanted.append(recordID)
      }
      // What's noted as here is passed on at once, each 100: should a later
      // lot fail, this one isn't fetched again, nor by the engine.
      for start in stride(from: 0, to: wanted.count, by: 100) {
        let ids = Array(wanted[start..<min(start + 100, wanted.count)])
        let results = try await container.privateCloudDatabase.configuredWith(
          group: Self.soon("Ask iCloud")
        ) { try await $0.records(for: ids) }
        guard engine === self.engine else { return }
        let pending = pendingIDs(engine)
        var received: [Incoming] = []
        for (recordID, result) in results {
          // Deleted since, it's in the next changes.
          guard case .success(let record) = result else { continue }
          let id = recordID.recordName
          // The engine may have brought it in meanwhile.
          if Self.haveAsNew(serverRecords[id], record), !pending.contains(id) { continue }
          serverRecords[id] = Self.encodeSystemFields(record)
          if pending.contains(id), !takeOver(record, engine: engine) { continue }
          received.append(Self.incoming(record))
          brought.append(id)
        }
        receive(received)
        persistRecords()
      }
      // A deletion the engine brought in already isn't known here any more.
      let pending = pendingIDs(engine)
      var received: [Incoming] = []
      for deletion in page.deletions {
        deleted += 1
        let id = deletion.recordID.recordName
        guard serverRecords.removeValue(forKey: id) != nil else { continue }
        if pending.contains(id),
          !takeDeletion(deletion.recordID, knownHere: true, engine: engine)
        {
          continue
        }
        received.append(Incoming(seq: 0, id: id, deleted: true))
        brought.append(id)
      }
      receive(received)
      persistRecords()
      askedToken = page.changeToken
      if let data = try? NSKeyedArchiver.archivedData(
        withRootObject: page.changeToken, requiringSecureCoding: true)
      {
        try? data.write(to: Self.file("asked-token"), options: .atomic)
      }
      if !page.moreComing { break }
    }
    let looked = first ? "first look, \(changed) there" : "\(changed) changed, \(deleted) deleted"
    log(
      "Asked iCloud: \(looked); "
        + (brought.isEmpty ? "nothing new here" : "new here: \(Self.kinds(brought))"))
  }

  private func sent(_ event: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) {
    var retry: [CKSyncEngine.PendingRecordZoneChange] = []
    var zones: [CKSyncEngine.PendingDatabaseChange] = []
    if !event.savedRecords.isEmpty {
      log("Saved in iCloud: \(Self.kinds(event.savedRecords.map(\.recordID.recordName)))")
    }
    if !event.deletedRecordIDs.isEmpty {
      log("Deleted in iCloud: \(Self.kinds(event.deletedRecordIDs.map(\.recordName)))")
    }
    for record in event.savedRecords {
      let id = record.recordID.recordName
      serverRecords[id] = Self.encodeSystemFields(record)
      try? FileManager.default.removeItem(at: Self.previewFile(for: id))
      // Changed again while it was on its way: that goes too.
      if let sentVersion = inFlight.removeValue(forKey: id), outbox[id]?.version == sentVersion {
        if needsUpload(id) {
          outbox[id]?.sentVersion = sentVersion
        } else {
          outbox[id] = nil
        }
      } else if outbox[id] != nil {
        retry.append(.saveRecord(record.recordID))
      }
      // Deleted elsewhere while it was on its way.
      if deleteAfter.remove(id) != nil {
        retry.append(.deleteRecord(record.recordID))
      }
    }
    var refused: CKError?
    var full = false
    for failure in event.failedRecordSaves {
      let recordID = failure.record.recordID
      let id = recordID.recordName
      inFlight[id] = nil
      // Not saved, so there's nothing to delete again.
      deleteAfter.remove(id)
      guard outbox[id] != nil else {
        // Deleted here, or taken from elsewhere, meanwhile: not to be sent
        // again, nor said to have failed.
        log("Not saved: \(Self.tag(id)): \(Self.describe(failure.error)); no longer to be")
        continue
      }
      let next: String
      switch failure.error.code {
      case .serverRecordChanged:
        // Changed elsewhere since, as when two devices have the same thread
        // open: the one changed last wins, here and there.
        let server = failure.error.serverRecord
        if let server {
          serverRecords[id] = Self.encodeSystemFields(server)
        }
        if let server, SyncRules.isNewer(Self.changedAt(server), than: mine(id)) {
          outbox[id] = nil
          receive([Self.incoming(server)])
          next = "theirs is newer, taken here"
        } else {
          retry.append(.saveRecord(recordID))
          next = "sending again over it"
        }
      case .zoneNotFound:
        zones.append(.saveZone(CKRecordZone(zoneID: recordID.zoneID)))
        serverRecords[id] = nil
        retry.append(.saveRecord(recordID))
        next = "making the zone, sending again"
      case .unknownItem:
        serverRecords[id] = nil
        retry.append(.saveRecord(recordID))
        next = "sending again as new"
      case .quotaExceeded:
        // Kept in the outbox, and tried again from start() or "send".
        full = true
        next = "kept till there's room"
      case let code where Self.retriedByEngine(code):
        next = "the engine sends it again"
      case .assetFileNotFound, .assetFileModified:
        // Its thumbnail went, or changed, while it went up: it's sent again
        // as it is now (see record(for:)).
        retry.append(.saveRecord(recordID))
        next = "sending again"
      default:
        // Kept in the outbox too; said, not dropped.
        refused = failure.error
        refusedIDs.insert(id)
        next = "refused; kept for Sync now"
      }
      log("Not saved: \(Self.tag(id)): \(Self.describe(failure.error)); \(next)")
    }
    for (recordID, error) in event.failedRecordDeletes {
      // Gone already, as a saved file's file that never went up apart.
      if error.code == .unknownItem { continue }
      log("Not deleted: \(Self.tag(recordID.recordName)): \(Self.describe(error))")
      serverRecords[recordID.recordName] = nil
      if !Self.retriedByEngine(error.code) { refused = error }
    }
    settle(refused: refused, full: full, saved: !event.savedRecords.isEmpty)
    for recordID in event.deletedRecordIDs {
      serverRecords[recordID.recordName] = nil
    }
    persistOutbox()
    persistRecords()
    engine.state.add(pendingDatabaseChanges: zones)
    engine.state.add(pendingRecordZoneChanges: retry)
    sendStatus()
  }

  /// Brings problem and lastError up to what a send just found.
  private func settle(refused: CKError?, full: Bool, saved: Bool) {
    if let refused {
      lastError = "\(refused.localizedDescription) (CloudKit error \(refused.code.rawValue))"
    }
    // Refused ones that were saved since, or are no longer to be.
    refusedIDs = refusedIDs.filter { outbox[$0] != nil }
    if refused == nil, refusedIDs.isEmpty {
      lastError = nil
    }
    if refused != nil || !refusedIDs.isEmpty {
      problem = "failed"
    } else if full {
      problem = "quotaExceeded"
    } else if problem == "failed" || (problem == "quotaExceeded" && saved) {
      problem = nil
    }
  }

  // MARK: Saved files

  /// A saved file going up, of a version of its change.
  private struct Upload {
    let operation: CKModifyRecordsOperation
    let bytes: Int64
    let version: Int
    let started = Date()
    var progress = 0.0
  }

  /// The saved files going up, by their changes' ids. They go up apart from
  /// the engine, as records of their own in the files zone: it sends a batch
  /// at a time, so a bookmark waited behind a video, and its uploads ran at
  /// a tenth of the connection's speed, whatever priority it was asked for.
  /// One at a time while the app's open, so each is there as soon as can
  /// be; when it's left, all that are waiting (see flush).
  private var uploads: [String: Upload] = [:]
  private var progressSent = Date.distantPast

  /// The one going up the longest, whose progress is shown in Settings.
  private var firstUpload: (id: String, upload: Upload)? {
    uploads.min { $0.value.started < $1.value.started }.map { ($0.key, $0.value) }
  }
  /// When to try again after iCloud couldn't take one; Sync now doesn't
  /// wait. distantFuture: not till Sync now or the next launch.
  private var uploadAfter: Date?
  private var uploadTimer: Task<Void, Never>?

  /// The record a saved file's file goes in: of its own name, so it's not
  /// taken for the saved file's record.
  private static func fileRecordID(_ id: String) -> CKRecord.ID {
    CKRecord.ID(recordName: "file.\(id)", zoneID: filesZoneID)
  }

  /// Starts the next saved file going up, oldest change first, unless one
  /// is going up or it's waiting to try again; or, with [all], every one
  /// that's waiting. Refused ones only for Sync now.
  private func uploadNext(includingRefused: Bool = false, all: Bool = false) {
    guard engine != nil, !resumingUploads, all || uploads.isEmpty else { return }
    if let after = uploadAfter, after > Date() { return }
    uploadAfter = nil
    let waiting = outbox.filter { needsUpload($0.key) && uploads[$0.key] == nil }
      .filter { includingRefused || !refusedIDs.contains($0.key) }
      .sorted { $0.value.version < $1.value.version }
    for (id, item) in waiting {
      guard let path = item.media else { continue }
      guard FileManager.default.fileExists(atPath: path) else {
        log("Not uploaded, its file is gone here: \(Self.tag(id))")
        outbox[id] = nil
        continue
      }
      let bytes =
        (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?
        .int64Value ?? 0
      let record = CKRecord(recordType: Self.fileRecordType, recordID: Self.fileRecordID(id))
      record["media"] = CKAsset(fileURL: URL(fileURLWithPath: path))
      let operation = CKModifyRecordsOperation(recordsToSave: [record], recordIDsToDelete: nil)
      // Over what's there, as when it's saved again.
      operation.savePolicy = .allKeys
      operation.group = Self.soon("Saved file")
      operation.configuration.qualityOfService = .userInitiated
      // Goes on when the app's left, or ended: iCloud's daemon runs it, and
      // keeps what it said for when the app's back (see resumeUploads).
      operation.configuration.isLongLived = true
      attach(operation, id)
      uploads[id] = Upload(operation: operation, bytes: bytes, version: item.version)
      longUploads[operation.operationID] = LongUpload(id: id, version: item.version, bytes: bytes)
      persistLongUploads()
      log("Uploading \(Self.tag(id)): \(Self.megabytes([path]))")
      container.privateCloudDatabase.add(operation)
      if !all { break }
    }
    persistOutbox()
    sendStatus()
  }

  /// Sets what [operation], uploading [id]'s file, calls back.
  private func attach(_ operation: CKModifyRecordsOperation, _ id: String) {
    let saved = SaveResult()
    // Called on CloudKit's queue, not the actor's.
    let operationID = operation.operationID
    operation.perRecordProgressBlock = { @Sendable _, progress in
      Task { await self.progressed(id, operationID, progress) }
    }
    operation.perRecordSaveBlock = { @Sendable _, result in saved.result = result }
    operation.modifyRecordsResultBlock = { @Sendable whole in
      Task { await self.finishUpload(id, operationID, saved.result, whole) }
    }
  }

  /// Uploads going on, long-lived, by their operations' IDs: whose file,
  /// of which version of its change, and how big.
  private struct LongUpload: Codable {
    var id: String
    var version: Int
    var bytes: Int64
  }
  private var longUploads: [String: LongUpload] = [:]
  /// Uploads wait while those from before the app was ended are looked for.
  private var resumingUploads = false

  private func persistLongUploads() {
    if let data = try? JSONEncoder().encode(longUploads) {
      try? data.write(to: Self.file("uploads.json"), options: .atomic)
    }
  }

  /// Picks up the uploads that were going on when the app was ended: still
  /// going, or done since, in which case what they said comes now. One that
  /// iCloud no longer has goes again.
  private func resumeUploads() {
    guard !longUploads.isEmpty, !resumingUploads else { return }
    resumingUploads = true
    let engineThen = engine
    Task {
      for (operationID, entry) in longUploads {
        let found = try? await container.longLivedOperation(for: operationID)
        guard engine === engineThen else { return }
        longUploads[operationID] = nil
        guard let operation = found as? CKModifyRecordsOperation, uploads[entry.id] == nil,
          outbox[entry.id]?.version == entry.version
        else {
          found?.cancel()
          continue
        }
        attach(operation, entry.id)
        uploads[entry.id] = Upload(operation: operation, bytes: entry.bytes, version: entry.version)
        longUploads[operationID] = entry
        log("Uploading \(Self.tag(entry.id)): going on from before")
        container.add(operation)
      }
      persistLongUploads()
      resumingUploads = false
      sendStatus()
      uploadNext()
    }
  }

  private func progressed(_ id: String, _ operationID: String, _ progress: Double) {
    guard uploads[id]?.operation.operationID == operationID else { return }
    uploads[id]?.progress = progress
    if progress >= 1 || Date().timeIntervalSince(progressSent) > 0.5 {
      progressSent = Date()
      sendStatus()
    }
  }

  private func finishUpload(
    _ id: String, _ operationID: String, _ saved: Result<CKRecord, Error>?,
    _ whole: Result<Void, Error>
  ) {
    guard let current = uploads[id], current.operation.operationID == operationID else { return }
    uploads[id] = nil
    longUploads[operationID] = nil
    persistLongUploads()
    let error: Error?
    switch (saved, whole) {
    case (.success?, _):
      log("Saved in iCloud: \(Self.tag(id)), \(String(format: "%.1f MB", Double(current.bytes) / 1_048_576))")
      if outbox[id]?.version == current.version, let engine {
        // Its record goes again, saying the file's there.
        nextVersion += 1
        outbox[id]?.fileBytes = current.bytes
        outbox[id]?.version = nextVersion
        engine.state.add(pendingRecordZoneChanges: [.saveRecord(Self.recordID(id))])
        sendSoon()
      } else if outbox[id] == nil, let engine {
        // Deleted here while it went up: its file goes too.
        engine.state.add(pendingRecordZoneChanges: [.deleteRecord(Self.fileRecordID(id))])
        sendSoon()
      }
      // Otherwise, saved again meanwhile: that goes up next.
      settle(refused: nil, full: false, saved: true)
      error = nil
    case (.failure(let failed)?, _):
      error = failed
    case (nil, .failure(let failed)):
      error = failed
    case (nil, .success):
      error = CKError(.internalError)
    }
    if let error {
      handleUploadFailure(id, error)
    }
    persistOutbox()
    sendStatus()
    if let after = uploadAfter, after > Date() {
      uploadTimer?.cancel()
      if after != .distantFuture {
        uploadTimer = Task {
          try? await Task.sleep(for: .seconds(max(1, after.timeIntervalSinceNow)))
          if !Task.isCancelled { uploadNext() }
        }
      }
    } else {
      uploadNext()
    }
  }

  private func handleUploadFailure(_ id: String, _ error: Error) {
    let ckError = error as? CKError ?? CKError(.internalError)
    var refused: CKError?
    var full = false
    let next: String
    switch ckError.code {
    case .operationCancelled where outbox[id] == nil:
      // Stopped on purpose, as it was removed: nothing went wrong.
      log("Upload stopped: \(Self.tag(id)), removed meanwhile")
      settle(refused: nil, full: false, saved: false)
      return
    case .zoneNotFound:
      engine?.state.add(
        pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: Self.filesZoneID))])
      sendSoon()
      uploadAfter = Date().addingTimeInterval(5)
      next = "making the zone, sending again"
    case .quotaExceeded:
      full = true
      uploadAfter = .distantFuture
      next = "kept till there's room"
    case .operationCancelled:
      // As when iOS stopped the app running after it was left.
      uploadAfter = Date().addingTimeInterval(5)
      next = "trying again"
    case let code where Self.retriedByEngine(code):
      let wait = ckError.retryAfterSeconds ?? 30
      uploadAfter = Date().addingTimeInterval(wait)
      next = "trying again in \(Int(wait)) s"
    default:
      refused = ckError
      refusedIDs.insert(id)
      next = "refused; kept for Sync now"
    }
    log("Not saved: \(Self.tag(id)): \(Self.describe(ckError)); \(next)")
    settle(refused: refused, full: full, saved: false)
  }

  // MARK: Saved files coming down

  /// Saved files whose records came, to download, in the order Dart asked
  /// for them; the one coming down now, and how far.
  private var downloads: [String] = []
  /// Saved files being asked about (see queueDownloads).
  private var lookingUp = Set<String>()
  private var download: (id: String, operation: CKFetchRecordsOperation)?
  private var downloadProgress = 0.0
  private var downloadSent = Date.distantPast
  private var downloadAfter: Date?
  private var downloadTimer: Task<Void, Never>?

  /// Queues the files of [ids] to come down, of those that are in iCloud:
  /// asked for, with nothing of them, all at once. A placeholder's file can
  /// be there before its record says so, its device having gone on
  /// uploading after it was left. Returns which of [ids] are in iCloud, as
  /// far as it looked: those on their way already are.
  private func queueDownloads(_ ids: [String]) async throws -> [String] {
    // Nor those another ask is looking up now, as at launch.
    let asked = ids.filter {
      download?.id != $0 && !downloads.contains($0) && !lookingUp.contains($0)
    }
    lookingUp.formUnion(asked)
    defer { lookingUp.subtract(asked) }
    let onTheirWay = Set(ids).subtracting(asked)
    var there: [String] = []
    for start in stride(from: 0, to: asked.count, by: 200) {
      let chunk = asked[start..<min(start + 200, asked.count)].map(Self.fileRecordID)
      let results: [CKRecord.ID: Result<CKRecord, Error>]
      do {
        results = try await container.privateCloudDatabase.configuredWith(
          group: Self.soon("Saved files there?")
        ) { try await $0.records(for: chunk, desiredKeys: []) }
      } catch let error as CKError where error.code == .zoneNotFound {
        return Array(onTheirWay)
      }
      for (recordID, result) in results {
        if case .success = result { there.append(String(recordID.recordName.dropFirst(5))) }
      }
    }
    let known = Array(onTheirWay.union(there))
    guard engine != nil else { return known }
    let new = there.filter { download?.id != $0 && !downloads.contains($0) }
    if !asked.isEmpty {
      log("Asked for \(asked.count) saved file(s); \(new.count) there to come down")
    }
    // In the order asked for.
    downloads.append(contentsOf: asked.filter(new.contains))
    downloadNext()
    sendStatus()
    return known
  }

  /// Starts the next saved file coming down, one at a time.
  private func downloadNext() {
    guard download == nil, engine != nil, !downloads.isEmpty else { return }
    if let after = downloadAfter, after > Date() { return }
    downloadAfter = nil
    let id = downloads.removeFirst()
    let operation = CKFetchRecordsOperation(recordIDs: [Self.fileRecordID(id)])
    operation.desiredKeys = ["media"]
    operation.group = Self.soon("Saved file down")
    operation.configuration.qualityOfService = .userInitiated
    let fetched = FetchResult()
    // Called on CloudKit's queue: the file's copied while it's sure to be
    // there.
    operation.perRecordProgressBlock = { @Sendable _, progress in
      Task { await self.downloadProgressed(id, progress) }
    }
    operation.perRecordResultBlock = { @Sendable _, result in
      fetched.result = result.map { Self.keep($0["media"] as? CKAsset) }
    }
    operation.fetchRecordsResultBlock = { @Sendable whole in
      Task { await self.finishDownload(id, fetched.result, whole) }
    }
    download = (id, operation)
    downloadProgress = 0
    log("Downloading \(Self.tag(id))")
    sendStatus()
    container.privateCloudDatabase.add(operation)
  }

  private func downloadProgressed(_ id: String, _ progress: Double) {
    guard download?.id == id else { return }
    downloadProgress = progress
    if progress >= 1 || Date().timeIntervalSince(downloadSent) > 0.5 {
      downloadSent = Date()
      sendStatus()
    }
  }

  private func finishDownload(
    _ id: String, _ fetched: Result<String?, Error>?, _ whole: Result<Void, Error>
  ) {
    guard download?.id == id else { return }
    download = nil
    let error: Error?
    switch (fetched, whole) {
    case (.success(let path?)?, _):
      log("Downloaded \(Self.tag(id)): \(Self.megabytes([path]))")
      receive([Incoming(seq: 0, id: id, kind: "saved", media: path, fileOnly: true)])
      error = nil
    case (.success(nil)?, _):
      log("Not downloaded: \(Self.tag(id)): no file in it")
      error = nil
    case (.failure(let failed)?, _), (nil, .failure(let failed)):
      error = failed
    case (nil, .success):
      error = CKError(.internalError)
    }
    if let error {
      let ckError = error as? CKError ?? CKError(.internalError)
      let next: String
      switch ckError.code {
      case .unknownItem, .zoneNotFound:
        // Deleted, or not up yet: its record says when it is.
        next = "not in iCloud"
      case .operationCancelled where engine == nil:
        next = "sync is off"
      case let code where code == .operationCancelled || Self.retriedByEngine(code):
        let wait = code == .operationCancelled ? 5 : ckError.retryAfterSeconds ?? 30
        downloads.insert(id, at: 0)
        downloadAfter = Date().addingTimeInterval(wait)
        next = "trying again in \(Int(wait)) s"
      default:
        // The others go on; it's asked for again when the app next starts.
        next = "asked for again next launch"
      }
      log("Not downloaded: \(Self.tag(id)): \(Self.describe(ckError)); \(next)")
    }
    sendStatus()
    if let after = downloadAfter, after > Date() {
      downloadTimer?.cancel()
      if after != .distantFuture {
        downloadTimer = Task {
          try? await Task.sleep(for: .seconds(max(1, after.timeIntervalSinceNow)))
          if !Task.isCancelled { downloadNext() }
        }
      }
    } else {
      downloadNext()
    }
  }

  // MARK: Log

  /// What sync did lately, for the Sync log in Settings: kinds, counts and
  /// errors, each item as its kind and a short code, never what it is.
  private var logLines: [String]?
  private static let logLimit = 400
  private static let timeStyle = Date.ISO8601FormatStyle(
    includingFractionalSeconds: true, timeZone: .current)

  private func log(_ message: String) {
    var lines = logLines ?? Self.loadLog()
    lines.append("\(Self.timeStyle.format(Date())) \(message)")
    if lines.count > Self.logLimit { lines.removeFirst(lines.count - Self.logLimit) }
    logLines = lines
    try? lines.joined(separator: "\n").write(
      to: Self.file("log.txt"), atomically: true, encoding: .utf8)
  }

  private static func loadLog() -> [String] {
    guard let text = try? String(contentsOf: file("log.txt"), encoding: .utf8) else { return [] }
    return text.split(separator: "\n").map(String.init)
  }

  /// The log, after how things stand now.
  private func logText() -> String {
    load()
    var head = [
      "NekoSurf iCloud sync log, \(Self.timeStyle.format(Date()))",
      "Signed for iCloud: \(Self.entitled ? "yes" : "no")",
      "Pushes: signed for \(Self.pushEnvironment); \(pushRegistration)",
      engine.map { "Engine: running; \(waitingSummary($0))" }
        ?? "Engine: not running; \(outbox.count) not in iCloud yet",
      "Running sends and fetches: \(busy)",
      "Waiting to be applied here: \(inbox.count)",
    ]
    if let problem { head.append("Problem: \(problem)") }
    if let lastError { head.append("iCloud said: \(lastError)") }
    if !refusedIDs.isEmpty { head.append("Refused: \(Self.kinds(Array(refusedIDs)))") }
    return (head + ["", "Newest last:"] + (logLines ?? Self.loadLog())).joined(separator: "\n")
  }

  /// What's waiting to go, as the outbox and [engine] each see it.
  private func waitingSummary(_ engine: CKSyncEngine) -> String {
    var saves = 0
    var deletes = 0
    for change in engine.state.pendingRecordZoneChanges {
      if case .saveRecord = change { saves += 1 } else { deletes += 1 }
    }
    let files = outbox.keys.filter(needsUpload).count
    var going = firstUpload.map {
      " Uploading \(Self.tag($0.id)), \(Int($0.upload.progress * 100)) %."
        + (uploads.count > 1 ? " \(uploads.count - 1) more going up." : "")
    } ?? ""
    if let download {
      going += " Downloading \(Self.tag(download.id)), \(Int(downloadProgress * 100)) %."
    }
    if !downloads.isEmpty { going += " \(downloads.count) to come down." }
    return "\(outbox.count) not in iCloud yet (\(files) with a file); engine to send: "
      + "\(saves) save(s), \(deletes) delete(s), "
      + "\(engine.state.pendingDatabaseChanges.count) zone change(s); on the way: \(inFlight.count)."
      + going
  }

  static func describe(_ error: Error) -> String {
    if let error = error as? CKError {
      let name = codeNames[error.code].map { " (\($0))" } ?? ""
      return "CloudKit error \(error.code.rawValue)\(name): \(error.localizedDescription)"
    }
    return "\(error.localizedDescription)"
  }

  private static let codeNames: [CKError.Code: String] = [
    .internalError: "internal error", .networkUnavailable: "no network",
    .networkFailure: "network failure", .serviceUnavailable: "iCloud unavailable",
    .requestRateLimited: "too many requests", .notAuthenticated: "not signed in",
    .unknownItem: "not found", .invalidArguments: "invalid arguments",
    .serverRecordChanged: "changed elsewhere", .serverRejectedRequest: "rejected",
    .operationCancelled: "cancelled", .zoneBusy: "iCloud busy", .quotaExceeded: "iCloud full",
    .zoneNotFound: "zone not found", .limitExceeded: "too big",
    .accountTemporarilyUnavailable: "account unavailable",
    .assetFileNotFound: "file not found", .assetFileModified: "file changed while going up",
  ]

  /// [id]'s kind and a short code for it, the same each time.
  static func tag(_ id: String) -> String {
    var hash: UInt32 = 2_166_136_261
    for byte in id.utf8 {
      hash = (hash ^ UInt32(byte)) &* 16_777_619
    }
    return "\(kind(of: id))#\(String(format: "%06x", hash & 0xFFFFFF))"
  }

  private static func kind(of id: String) -> String {
    String(id.prefix { $0 != "." && $0 != ":" })
  }

  /// How many of each kind [ids] are, as "2 saved, 1 bookmark".
  static func kinds(_ ids: [String]) -> String {
    var counts: [String: Int] = [:]
    for id in ids { counts[kind(of: id), default: 0] += 1 }
    if counts.isEmpty { return "nothing" }
    return counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }
      .joined(separator: ", ")
  }

  static func megabytes(_ paths: [String]) -> String {
    let bytes = paths.reduce(Int64(0)) { sum, path in
      sum
        + ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?
          .int64Value ?? 0)
    }
    return String(format: "%.1f MB", Double(bytes) / 1_048_576)
  }

  // MARK: Storage

  private func receive(_ items: [Incoming]) {
    if items.isEmpty { return }
    var seq = (inbox.last?.seq ?? UserDefaults.standard.integer(forKey: "cloudSync.seq"))
    for var item in items {
      seq += 1
      item.seq = seq
      inbox.append(item)
    }
    UserDefaults.standard.set(seq, forKey: "cloudSync.seq")
    persistInbox()
    if !holdingInbox { notify("inbox", nil) }
  }

  /// What the engine fetches waits in the inbox till it's done, and goes
  /// to Dart at once: a catch-up comes in batches, and each applied on its
  /// own changed Continue reading and the Saved tab again and again. Not
  /// for longer than holdLimit, in case the engine never says it's done.
  private var holdingInbox: Bool {
    guard let holdingSince else { return false }
    return Date().timeIntervalSince(holdingSince) < Self.holdLimit
  }

  private static let holdLimit: TimeInterval = 30

  private func holdInbox() {
    fetching += 1
    guard holdingSince == nil else { return }
    let since = Date()
    holdingSince = since
    Task {
      try? await Task.sleep(for: .seconds(Self.holdLimit))
      if holdingSince == since { releaseInbox() }
    }
  }

  private func releaseInbox() {
    fetching = 0
    guard holdingSince != nil else { return }
    holdingSince = nil
    if !inbox.isEmpty { notify("inbox", nil) }
  }

  /// A small JPEG of the saved picture [media], for the record [id] (see
  /// record(for:)); nil if it isn't a picture ImageIO can read, as a video.
  private static func preview(of media: String, for id: String) -> String? {
    let url = previewFile(for: id)
    if FileManager.default.fileExists(atPath: url.path) { return url.path }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 480,
    ]
    guard
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: media) as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard
      let destination = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(
      destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
    return CGImageDestinationFinalize(destination) ? url.path : nil
  }

  /// Gives the records of saved pictures in iCloud from before they went
  /// with a preview (see record(for:)) one, made from [items]' files here
  /// (id and media), so another device shows them while they come down.
  /// Only the thumbnail is saved, over what's there: their files stay as
  /// they are. Dart asks once; throws, to be asked again, if iCloud can't
  /// be reached. How many it added.
  private func addPreviews(_ items: [[String: Any]]) async throws -> Int {
    let known: [(String, String, CKRecord)] = items.compactMap { item in
      guard let id = item["id"] as? String, let media = item["media"] as? String,
        outbox[id] == nil, let record = serverRecords[id].flatMap(Self.decodeRecord)
      else { return nil }
      return (id, media, record)
    }
    var added = 0
    var failed: CKError?
    for start in stride(from: 0, to: known.count, by: 50) {
      let chunk = known[start..<min(start + 50, known.count)]
      let files = chunk.map { id, media, _ in (id, media) }
      // Made off the actor: a few hundred pictures take a while.
      let previews: [String: String] = await Task.detached {
        var made: [String: String] = [:]
        for (id, media) in files {
          if FileManager.default.fileExists(atPath: media),
            let preview = Self.preview(of: media, for: id)
          {
            made[id] = preview
          }
        }
        return made
      }.value
      let records: [CKRecord] = chunk.compactMap { id, _, record in
        guard let preview = previews[id], engine != nil else { return nil }
        record["thumbnail"] = CKAsset(fileURL: URL(fileURLWithPath: preview))
        return record
      }
      if records.isEmpty { continue }
      let (saved, _) = try await container.privateCloudDatabase.configuredWith(
        group: Self.soon("Previews")
      ) {
        try await $0.modifyRecords(
          saving: records, deleting: [], savePolicy: .changedKeys, atomically: false)
      }
      for (recordID, result) in saved {
        let id = recordID.recordName
        try? FileManager.default.removeItem(at: Self.previewFile(for: id))
        switch result {
        case .success(let record):
          // As it is now: fetched back, it's not taken as new.
          if serverRecords[id] != nil { serverRecords[id] = Self.encodeSystemFields(record) }
          added += 1
        case .failure(let error):
          // Deleted meanwhile is fine; offline, it's all tried again.
          if let error = error as? CKError, Self.retriedByEngine(error.code) { failed = error }
        }
      }
      persistRecords()
    }
    log("Previews added in iCloud: \(added) of \(known.count) saved file(s)")
    if let failed { throw failed }
    return added
  }

  /// Where the record [id]'s preview is kept till it's in iCloud.
  private static func previewFile(for id: String) -> URL {
    file("previews").appendingPathComponent(
      (id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? tag(id)) + ".jpg")
  }

  /// A copy of [asset]'s file, which CloudKit may clear out of its cache.
  private static func keep(_ asset: CKAsset?) -> String? {
    guard let url = asset?.fileURL else { return nil }
    let folder = file("incoming")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let copy = folder.appendingPathComponent(UUID().uuidString)
    do {
      try FileManager.default.copyItem(at: url, to: copy)
      return copy.path
    } catch {
      return nil
    }
  }

  private var loaded = false

  private func load() {
    if loaded { return }
    loaded = true
    let decoder = JSONDecoder()
    if let data = try? Data(contentsOf: Self.file("outbox.json")) {
      outbox = (try? decoder.decode([String: Outgoing].self, from: data)) ?? [:]
      nextVersion = outbox.values.map(\.version).max() ?? 0
    }
    if let data = try? Data(contentsOf: Self.file("inbox.json")) {
      inbox = (try? decoder.decode([Incoming].self, from: data)) ?? []
    }
    if let data = try? Data(contentsOf: Self.file("records.plist")) {
      serverRecords =
        (try? PropertyListDecoder().decode([String: Data].self, from: data)) ?? [:]
    }
    if let data = try? Data(contentsOf: Self.file("uploads.json")) {
      longUploads = (try? decoder.decode([String: LongUpload].self, from: data)) ?? [:]
    }
  }

  private func persistOutbox() {
    if let data = try? JSONEncoder().encode(outbox) {
      try? data.write(to: Self.file("outbox.json"), options: .atomic)
    }
  }

  private func persistInbox() {
    if let data = try? JSONEncoder().encode(inbox) {
      try? data.write(to: Self.file("inbox.json"), options: .atomic)
    }
  }

  private func persistRecords() {
    if let data = try? PropertyListEncoder().encode(serverRecords) {
      try? data.write(to: Self.file("records.plist"), options: .atomic)
    }
  }

  private static let folder: URL = {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let folder = support.appendingPathComponent("CloudSync", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }()

  private static func file(_ name: String) -> URL {
    folder.appendingPathComponent(name)
  }

  private static func recordID(_ id: String) -> CKRecord.ID {
    CKRecord.ID(recordName: id, zoneID: zoneID)
  }

  private static func encodeSystemFields(_ record: CKRecord) -> Data {
    let coder = NSKeyedArchiver(requiringSecureCoding: true)
    record.encodeSystemFields(with: coder)
    coder.finishEncoding()
    return coder.encodedData
  }

  private static func decodeRecord(_ data: Data) -> CKRecord? {
    guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
    coder.requiresSecureCoding = true
    defer { coder.finishDecoding() }
    return CKRecord(coder: coder)
  }
}
