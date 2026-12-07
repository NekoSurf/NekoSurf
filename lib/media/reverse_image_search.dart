import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_chan/chan/archives.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/media/frame_search.dart';
import 'package:flutter_chan/ui/back_swipe_route.dart';
import 'package:flutter_chan/ui/dash_menu.dart';
import 'package:flutter_chan/ui/open_url.dart';
import 'package:flutter_chan/ui/toast.dart';

/// Search engines that take an image by its address, in the order the menu
/// lists them.
final List<({String name, Uri Function(String image) url})>
reverseSearchEngines = [
  (
    name: 'Google',
    url: (String image) => Uri.https('www.google.com', '/searchbyimage', {
      'image_url': image,
      'safe': 'off',
      'sbisrc': 'cr_1',
    }),
  ),
  (
    name: 'Google Lens',
    url: (String image) =>
        Uri.https('lens.google.com', '/uploadbyurl', {'url': image}),
  ),
  (
    name: 'Yandex',
    url: (String image) => Uri.https('yandex.com', '/images/search', {
      'rpt': 'imageview',
      'url': image,
    }),
  ),
  (
    name: 'Bing',
    url: (String image) => Uri.https('www.bing.com', '/images/search', {
      'view': 'detailv2',
      'iss': 'sbi',
      'q': 'imgurl:$image',
    }),
  ),
  (
    name: 'SauceNAO',
    url: (String image) =>
        Uri.https('saucenao.com', '/search.php', {'url': image}),
  ),
  (
    name: 'IQDB',
    url: (String image) => Uri.https('iqdb.org', '/', {'url': image}),
  ),
  (
    name: 'TinEye',
    url: (String image) => Uri.https('tineye.com', '/search', {'url': image}),
  ),
  (
    name: 'trace.moe',
    url: (String image) => Uri.https('trace.moe', '/', {'url': image}),
  ),
];

/// The image the engines are given for [post]: the file itself, or for a
/// video its thumbnail, since none of them take videos.
String imageToSearch(Post post) =>
    post.isVideo ? post.thumbnailUrl : post.fileUrl;

/// The archives that keep [post]'s board, to look in for other posts of the
/// same file; none when its MD5 isn't known.
List<ThreadArchive> archivesToSearch(Post post) => post.md5 == null
    ? const <ThreadArchive>[]
    : threadArchives.where((a) => a.keeps(post.board)).toList();

/// A menu of where to search for [post]'s image or video: for a video
/// that can give the [frame] it shows, that frame first; then the archives,
/// for the same file posted elsewhere; then the search engines.
void showReverseImageSearchMenu(
  BuildContext anchor,
  Post post, {
  Future<Uint8List?> Function()? frame,
}) {
  final String image = imageToSearch(post);
  final List<ThreadArchive> archives = archivesToSearch(post);
  showDashMenu(
    anchor,
    title: post.isVideo ? 'Search video on…' : 'Search image on…',
    entries: [
      if (post.isVideo && frame != null) ...[
        DashMenuEntry(
          title: 'This frame…',
          icon: CupertinoIcons.film,
          onPressed: () => _searchFrame(anchor, frame),
        ),
        const DashMenuDivider(),
      ],
      for (final ThreadArchive archive in archives)
        DashMenuEntry(
          title: archive.name,
          icon: CupertinoIcons.archivebox,
          onPressed: () =>
              openUrl(archive.imageSearch(post.board, post.md5!).toString()),
        ),
      if (archives.isNotEmpty) const DashMenuDivider(),
      for (final engine in reverseSearchEngines)
        DashMenuEntry(
          title: engine.name,
          icon: CupertinoIcons.search,
          onPressed: () => openUrl(engine.url(image).toString()),
        ),
    ],
  );
}

/// Takes the frame the video shows now and asks where to search it.
Future<void> _searchFrame(
  BuildContext anchor,
  Future<Uint8List?> Function() frame,
) async {
  final Uint8List? jpeg = await frame();
  if (!anchor.mounted) {
    return;
  }
  if (jpeg == null) {
    showToast(anchor, "The video hasn't shown a frame yet");
    return;
  }
  await showUploadSearchMenu(anchor, SearchImage(jpeg), what: 'This frame');
}

/// A menu of the sites that take an uploaded picture, to search [image] on:
/// [what] it is ("This frame") heads the page each opens.
Future<void> showUploadSearchMenu(
  BuildContext anchor,
  SearchImage image, {
  required String what,
}) async {
  void open(Widget page) =>
      Navigator.of(anchor).push(BackSwipePageRoute<void>(builder: (_) => page));
  await showDashMenu(
    anchor,
    title: 'Search ${what.toLowerCase()} on…',
    entries: [
      for (final FrameSearchSite site in frameSearchSites)
        DashMenuEntry(
          title: site.name,
          icon: CupertinoIcons.search,
          onPressed: () =>
              open(FrameSearchPage(site: site, image: image, what: what)),
        ),
      DashMenuEntry(
        title: 'trace.moe',
        icon: CupertinoIcons.search,
        onPressed: () => open(TraceMoePage(image: image, what: what)),
      ),
    ],
  );
}
