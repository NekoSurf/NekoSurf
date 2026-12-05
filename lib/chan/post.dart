import 'package:flutter_chan/chan/post_text.dart';
import 'package:flutter_chan/chan/urls.dart' as urls;

class Post {
  Post({
    required this.board,
    required this.no,
    this.sticky,
    this.closed,
    this.name,
    this.sub,
    this.com,
    this.filename,
    this.ext,
    this.md5,
    this.fsize,
    this.w,
    this.h,
    this.tnW,
    this.tnH,
    this.tim,
    this.time,
    this.resto,
    this.replies,
    this.images,
    this.lastModified,
    this.country,
    this.countryName,
    this.archived,
    this.id,
    this.trip,
    this.capcode,
    this.spoiler,
    this.filedeleted,
    this.archivedFileUrl,
    this.archivedThumbnailUrl,
    this.deleted = false,
  });

  /// A post of [board], as 4chan's API describes it.
  factory Post.fromJson(Map<String, dynamic> json, String board) => Post(
    no: json['no'] as int,
    sticky: json['sticky'] as int?,
    closed: json['closed'] as int?,
    name: json['name'] as String?,
    sub: json['sub'] as String?,
    com: json['com'] as String?,
    filename: json['filename'] as String?,
    ext: json['ext'] as String?,
    md5: json['md5'] as String?,
    fsize: json['fsize'] as int?,
    w: json['w'] as int?,
    h: json['h'] as int?,
    tnW: json['tn_w'] as int?,
    tnH: json['tn_h'] as int?,
    tim: json['tim'] as int?,
    time: json['time'] as int?,
    resto: json['resto'] as int?,
    replies: json['replies'] as int?,
    images: json['images'] as int?,
    lastModified: json['last_modified'] as int?,
    country: json['country'] as String?,
    countryName: json['country_name'] as String?,
    board: board,
    archived: json['archived'] as int?,
    id: json['id'] as String?,
    trip: json['trip'] as String?,
    capcode: json['capcode'] as String?,
    spoiler: json['spoiler'] as int?,
    filedeleted: json['filedeleted'] as int?,
    archivedFileUrl: json['archived_file_url'] as String?,
    archivedThumbnailUrl: json['archived_thumbnail_url'] as String?,
    deleted: json['deleted'] == 1,
  );

  /// A thread's opening post as it's remembered (bookmarks, history), which
  /// is enough to show it until it's loaded. [thumbnailName] is a name on
  /// 4chan, or an archive's whole address (see [Post.thumbnailName]).
  factory Post.remembered({
    required String board,
    required int no,
    String? sub,
    String? com,
    String? thumbnailName,
  }) {
    final bool archived = thumbnailName?.startsWith('https://') ?? false;
    final String? name = archived
        ? Uri.tryParse(thumbnailName!)?.pathSegments.lastOrNull
        : thumbnailName;
    return Post(
      board: board,
      no: no,
      sub: sub,
      com: com,
      tim: name != null && name.endsWith(_thumbnailSuffix)
          ? int.tryParse(
              name.substring(0, name.length - _thumbnailSuffix.length),
            )
          : null,
      archivedThumbnailUrl: archived ? thumbnailName : null,
    );
  }

  /// The post as 4chan's API describes it, for [Post.fromJson] to read back.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'no': no,
    'sticky': ?sticky,
    'closed': ?closed,
    'name': ?name,
    'sub': ?sub,
    'com': ?com,
    'filename': ?filename,
    'ext': ?ext,
    'md5': ?md5,
    'fsize': ?fsize,
    'w': ?w,
    'h': ?h,
    'tn_w': ?tnW,
    'tn_h': ?tnH,
    'tim': ?tim,
    'time': ?time,
    'resto': ?resto,
    'replies': ?replies,
    'images': ?images,
    'last_modified': ?lastModified,
    'country': ?country,
    'country_name': ?countryName,
    'archived': ?archived,
    'id': ?id,
    'trip': ?trip,
    'capcode': ?capcode,
    'spoiler': ?spoiler,
    'filedeleted': ?filedeleted,
    'archived_file_url': ?archivedFileUrl,
    'archived_thumbnail_url': ?archivedThumbnailUrl,
    if (deleted) 'deleted': 1,
  };

  /// The post as it was, now that 4chan has deleted it from the thread.
  Post get markedDeleted => deleted
      ? this
      : Post.fromJson(<String, dynamic>{...toJson(), 'deleted': 1}, board);

  static const String _thumbnailSuffix = 's.jpg';

  final String board;
  final int no;
  final int? sticky;
  final int? closed;
  final String? name;
  final String? sub;
  final String? com;
  final String? filename;
  final String? ext;

  /// The file's MD5, in base64 as 4chan gives it, which archives search by.
  final String? md5;

  /// The attached file's size in bytes, when known.
  final int? fsize;
  final int? w;
  final int? h;
  final int? tnW;
  final int? tnH;
  final int? tim;
  final int? time;
  final int? resto;
  final int? replies;
  final int? images;
  final int? lastModified;
  final String? country;

  /// The name of [country], like "France".
  final String? countryName;
  final int? archived;

  /// The poster's ID in this thread, on boards that show them.
  final String? id;
  final String? trip;

  /// The staff role the post is by, like "mod".
  final String? capcode;
  final int? spoiler;

  /// 1 when the post had a file that's been deleted; 4chan then leaves out
  /// the file's details, so it has no [hasFile].
  final int? filedeleted;

  /// Where an archive keeps the attached file and its thumbnail, for a post
  /// loaded from one (see fetchArchivedThread) rather than from 4chan.
  final String? archivedFileUrl;
  final String? archivedThumbnailUrl;

  /// 4chan deleted it from the thread, which still has it as it last saw it
  /// (see mergeFreshPosts).
  final bool deleted;

  /// The upload ([tim]) if it's a spoiler, to cover it (see SpoilerCover).
  int? get spoilerUpload => spoiler == 1 ? tim : null;

  /// The name of its thumbnail, to keep showing it later; a spoiler has none.
  /// From an archive, its whole address, as 4chan no longer has it.
  String? get thumbnailName => tim == null || spoiler == 1
      ? null
      : archivedThumbnailUrl ?? '$tim$_thumbnailSuffix';

  /// The attached file's address; see [hasFile].
  String get fileUrl => archivedFileUrl ?? urls.file(board, tim, ext);

  /// The small JPEG of the attached file, videos included; see [hasFile].
  String get thumbnailUrl =>
      archivedThumbnailUrl ?? archivedFileUrl ?? urls.thumbnail(board, tim);

  /// What 4chan calls the attached file: `tim` is unique per upload.
  String get uploadName => '$tim$ext';

  /// The attached file as a short line: "1.2 MB · 1920×1080 · WEBM"; null
  /// when none of it is known.
  String? get fileDetails {
    final String? type = ext == null || ext!.length < 2
        ? null
        : ext!.substring(1).toUpperCase();
    final List<String> parts = <String>[
      if (fsize != null) formatFileSize(fsize!),
      if (w != null && h != null) '$w×$h',
      ?type,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  String get posterFileName => '$filename$ext';

  String get uploadId => '$tim';

  // Worked out once, as they're read on every rebuild of a thread and every
  // check of its filters.
  late final String? subject = () {
    final String? text = sub == null ? null : plainText(sub!).trim();
    return text == null || text.isEmpty ? null : text;
  }();

  late final String commentText = plainText(com ?? '').trim();

  late final String posterName = () {
    final String text = plainText(name ?? '').trim();
    return text.isEmpty ? 'Anonymous' : text;
  }();

  /// When it was posted; null if that isn't known.
  DateTime? get postedAt =>
      time == null ? null : DateTime.fromMillisecondsSinceEpoch(time! * 1000);

  String get title => subject ?? commentText;

  bool get isSticky => sticky == 1;

  bool get isArchived => archived == 1;

  bool get isClosed => closed == 1;

  bool get hasFile => tim != null && ext != null;

  /// Its file was deleted, as 4chan says where it was.
  bool get fileDeleted => filedeleted == 1 && !hasFile;

  /// Whether the attached file is a video; 4chan takes webm and mp4.
  bool get isVideo {
    final String? lower = ext?.toLowerCase();
    return lower == '.webm' || lower == '.mp4';
  }
}

/// [bytes] of one file, as people read them: "640 KB" or "1.2 MB".
String formatFileSize(int bytes) {
  const int kb = 1024;
  const int mb = 1024 * kb;
  if (bytes < mb) {
    return '${(bytes / kb).ceil()} KB';
  }
  return '${(bytes / mb).toStringAsFixed(1)} MB';
}
