import AVFoundation
import CloudKit
import CoreImage
import Flutter
import UIKit
import VideoToolbox

#if canImport(FoundationModels)
  import FoundationModels
#endif

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppSwitcherCover.watch()
    VideoAudio.mixWithOthers()
    playVP9OnTheChip()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Many of 4chan's webms are VP9, which iOS decodes on its video chip only
  /// for apps that ask; the player falls back to the processor otherwise, or
  /// where there's no such chip.
  private func playVP9OnTheChip() {
    // Xcode 26.2 is the first that knows of it on iOS.
    #if compiler(>=6.2.3)
      if #available(iOS 26.2, *) {
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
      }
    #endif
  }

  // What iOS says of pushes, for the iCloud sync log; CKSyncEngine handles
  // the pushes themselves.

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
    if let sync = CloudSyncChannel.sync { Task { await sync.registeredForPushes(nil) } }
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
    if let sync = CloudSyncChannel.sync { Task { await sync.registeredForPushes(error) } }
  }

  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    let fromICloud = CKNotification(fromRemoteNotificationDictionary: userInfo) != nil
    if let sync = CloudSyncChannel.sync { Task { await sync.pushCame(fromICloud: fromICloud) } }
    super.application(
      application, didReceiveRemoteNotification: userInfo,
      fetchCompletionHandler: completionHandler)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CloudSync") {
      CloudSyncChannel.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "VideoAudio") {
      VideoAudio.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AppIcon") {
      AppIconChannel.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "Digest") {
      DigestChannel.register(with: registrar)
    }
  }
}

/// Sums up a thread with the language model Apple Intelligence keeps on
/// the phone (ThreadDigester in Dart): nothing leaves the phone. On iOS
/// before 26, or a phone without Apple Intelligence, it says it can't.
enum DigestChannel {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "nekosurf/digest", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "availability":
        result(availability())
      case "respond":
        respond(call.arguments as? [String: Any], result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    FlutterEventChannel(
      name: "nekosurf/digest/stream", binaryMessenger: registrar.messenger()
    ).setStreamHandler(DigestStream())
  }

  /// A short answer at once, rather than streamed: what the search in a
  /// thread looks for besides the words typed (ThreadSearch in Dart).
  static func respond(_ args: [String: Any]?, result: @escaping FlutterResult) {
    guard let prompt = args?["prompt"] as? String,
      let instructions = args?["instructions"] as? String
    else {
      result(FlutterError(code: "failed", message: "No prompt", details: nil))
      return
    }
    let maxTokens = args?["maxTokens"] as? Int ?? 120
    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        Task { @MainActor in
          let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
          let session = LanguageModelSession(model: model, instructions: instructions)
          do {
            let response = try await session.respond(
              to: prompt,
              options: GenerationOptions(temperature: 0.2, maximumResponseTokens: maxTokens))
            result(response.content)
          } catch {
            result(DigestStream.flutterError(error))
          }
        }
        return
      }
    #endif
    result(FlutterError(code: "unavailable", message: nil, details: nil))
  }

  static func availability() -> [String: Any] {
    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        let model = SystemLanguageModel.default
        let name: String
        switch model.availability {
        case .available: name = "available"
        case .unavailable(.appleIntelligenceNotEnabled): name = "notEnabled"
        case .unavailable(.modelNotReady): name = "notReady"
        default: name = "unsupported"
        }
        return ["availability": name, "contextSize": model.contextSize]
      }
    #endif
    return ["availability": "unsupported"]
  }
}

/// Streams the model's answer to one prompt, all of it so far each time,
/// until it's done; a listener that goes away stops it.
final class DigestStream: NSObject, FlutterStreamHandler {
  private var task: Task<Void, Never>?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    guard let args = arguments as? [String: Any],
      let prompt = args["prompt"] as? String,
      let instructions = args["instructions"] as? String
    else {
      return FlutterError(code: "failed", message: "No prompt", details: nil)
    }
    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        task = Task { @MainActor in
          // Summing up what people posted, not writing anything new: the
          // guardrails for that let through the language threads are in.
          let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
          let session = LanguageModelSession(model: model, instructions: instructions)
          do {
            for try await snapshot in session.streamResponse(
              to: prompt, options: GenerationOptions(temperature: 0.3, maximumResponseTokens: 450))
            {
              if Task.isCancelled { return }
              events(snapshot.content)
            }
            events(FlutterEndOfEventStream)
          } catch {
            if Task.isCancelled { return }
            events(DigestStream.flutterError(error))
            events(FlutterEndOfEventStream)
          }
        }
        return nil
      }
    #endif
    return FlutterError(code: "unavailable", message: nil, details: nil)
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    task?.cancel()
    task = nil
    return nil
  }

  #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    static func flutterError(_ error: Error) -> FlutterError {
      FlutterError(code: code(of: error), message: error.localizedDescription, details: nil)
    }

    @available(iOS 26.0, *)
    private static func code(of error: Error) -> String {
      // What iOS 27 throws instead.
      if #available(iOS 27.0, *) {
        switch error {
        case LanguageModelError.contextSizeExceeded: return "tooLong"
        case LanguageModelError.guardrailViolation, LanguageModelError.refusal: return "refused"
        case LanguageModelError.unsupportedLanguageOrLocale: return "language"
        case SystemLanguageModel.Error.assetsUnavailable: return "unavailable"
        default: break
        }
      }
      let code: String
      switch error {
      case LanguageModelSession.GenerationError.exceededContextWindowSize:
        code = "tooLong"
      case LanguageModelSession.GenerationError.guardrailViolation,
        LanguageModelSession.GenerationError.refusal:
        code = "refused"
      case LanguageModelSession.GenerationError.unsupportedLanguageOrLocale:
        code = "language"
      case LanguageModelSession.GenerationError.assetsUnavailable:
        code = "unavailable"
      default:
        code = "failed"
      }
      return code
    }
  #endif
}

/// The icon on the home screen, chosen in Settings (AppIcon in Dart). The
/// app's own is AppIcon.icon, "Midnight"; the others are alternate icons,
/// AppIcon-<id>.icon, which Xcode lists in Info.plist.
enum AppIconChannel {
  private static let standard = "Midnight"
  private static let prefix = "AppIcon-"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "nekosurf/app_icon", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      let app = UIApplication.shared
      switch call.method {
      case "get":
        guard app.supportsAlternateIcons else {
          result(nil)
          return
        }
        result(app.alternateIconName.map { String($0.dropFirst(prefix.count)) } ?? standard)
      case "set":
        guard let id = (call.arguments as? [String: Any])?["id"] as? String else {
          result(FlutterError(code: "args", message: "No icon named", details: nil))
          return
        }
        let name = id == standard ? nil : prefix + id
        guard name != app.alternateIconName else {
          result(nil)
          return
        }
        app.setAlternateIconName(name) { error in
          DispatchQueue.main.async {
            if let error {
              result(
                FlutterError(code: "failed", message: error.localizedDescription, details: nil))
            } else {
              result(nil)
            }
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// How videos' sound goes with other apps' (music, a podcast). Left to
/// mpv, each video set iOS up for playback as it loaded, sound or not, so
/// scrolling past a muted video in a thread stopped whatever was playing.
/// The app does it instead (media_kit's iosManageAudioSession is off):
/// videos play alongside other audio, following the silent switch, until
/// one is heard (fullscreen, or unmuted in a thread). Then they take over,
/// as a video app's do, and sound with the switch on silent.
///
/// Other audio isn't told it may go on once no video is heard: that means
/// deactivating the session, which stops every player's audio output,
/// muted ones too, and mpv's video waits on its audio.
enum VideoAudio {
  // Not the main thread: activating the session can take a while.
  private static let queue = DispatchQueue(label: "nekosurf.videoaudio")

  /// Before any player exists.
  static func mixWithOthers() {
    try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "nekosurf/video_audio", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      guard call.method == "setHeard", let heard = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      queue.async {
        let session = AVAudioSession.sharedInstance()
        do {
          if heard {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
          } else {
            try session.setCategory(.ambient, mode: .default)
          }
        } catch {
          NSLog("VideoAudio: couldn't set the audio session up: \(error)")
        }
        DispatchQueue.main.async { result(nil) }
      }
    }
  }
}

/// When the scene goes away (the app is swiped out of the app switcher, or
/// iOS discards it), Flutter shuts Dart down. Video players' native threads
/// (mpv) can still call into Dart at that moment, which aborts the app and
/// shows up as a crash. Nothing is on screen anymore and a new scene would
/// start a fresh engine anyway, so end the process before that teardown.
class SceneDelegate: FlutterSceneDelegate {
  override func sceneDidDisconnect(_ scene: UIScene) {
    UserDefaults.standard.synchronize()
    _exit(0)
  }
}

/// With "Hide in the app switcher" on, blurs the app while it isn't active,
/// so the app switcher's picture of it shows nothing readable of what's open.
/// Watched through notifications, so FlutterSceneDelegate's own handling of
/// the same moments stays as it is.
enum AppSwitcherCover {
  /// The setting, as shared_preferences keeps it (SettingsProvider).
  private static let settingKey = "flutter.coverInAppSwitcher"
  private static let tag = 0x6E656B6F

  /// What's on screen, drawn a few dozen pixels wide, blurred and
  /// stretched back: nothing in it can be made out, not even a figure's
  /// outline, and it costs next to nothing. Dimmed, so bright pictures don't
  /// wash it out.
  private static func blurredCopy(of window: UIWindow) -> UIView {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 0.06
    // Opaque, filled first: any of it left undrawn mustn't let what's
    // open show through.
    format.opaque = true
    let tiny = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
      UIColor.black.setFill()
      context.fill(window.bounds)
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
    }
    let cover = UIImageView(image: blurred(tiny))
    cover.backgroundColor = .black
    cover.frame = window.bounds
    cover.contentMode = .scaleToFill
    cover.tag = tag
    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    let dim = UIView(frame: cover.bounds)
    dim.backgroundColor = UIColor.black.withAlphaComponent(0.45)
    dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    cover.addSubview(dim)
    return cover
  }

  /// [image], blurred by a few of its pixels, edges and all.
  private static func blurred(_ image: UIImage) -> UIImage {
    guard let input = CIImage(image: image) else { return image }
    let output = input.clampedToExtent().applyingGaussianBlur(sigma: 3)
      .cropped(to: input.extent)
    guard let cg = CIContext().createCGImage(output, from: input.extent) else {
      return image
    }
    return UIImage(cgImage: cg, scale: image.scale, orientation: .up)
  }

  static func watch() {
    let center = NotificationCenter.default
    // Leaving: the blur fades in as the app shrinks into the switcher.
    center.addObserver(
      forName: UIScene.willDeactivateNotification, object: nil, queue: .main
    ) { note in
      guard UserDefaults.standard.bool(forKey: settingKey),
        let window = (note.object as? UIWindowScene)?.windows.first,
        window.viewWithTag(tag) == nil
      else { return }
      let cover = blurredCopy(of: window)
      cover.alpha = 0
      window.addSubview(cover)
      UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut]) {
        cover.alpha = 1
      }
    }
    // Gone: iOS takes the switcher's picture of the app right after this,
    // so the blur must be whole by then, however far it had faded in.
    center.addObserver(
      forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main
    ) { note in
      (note.object as? UIWindowScene)?.windows.forEach {
        guard let cover = $0.viewWithTag(tag) else { return }
        cover.layer.removeAllAnimations()
        cover.alpha = 1
      }
    }
    // Back: it fades out. Untagged at once, so leaving again meanwhile
    // brings a fresh one rather than finding this one on its way out.
    center.addObserver(
      forName: UIScene.didActivateNotification, object: nil, queue: .main
    ) { note in
      (note.object as? UIWindowScene)?.windows.forEach {
        guard let cover = $0.viewWithTag(tag) else { return }
        cover.tag = 0
        UIView.animate(
          withDuration: 0.25, delay: 0, options: [.curveEaseIn, .beginFromCurrentState],
          animations: { cover.alpha = 0 },
          completion: { _ in cover.removeFromSuperview() })
      }
    }
  }
}
