import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_chan/board/thread_order.dart';
import 'package:flutter_chan/chan/archives.dart';
import 'package:flutter_chan/chan/catalog.dart';
import 'package:flutter_chan/saved/download_folder.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/settings/settings_widgets.dart';
import 'package:flutter_chan/thread/post_hiding.dart';
import 'package:flutter_chan/ui/colors.dart';
import 'package:flutter_chan/ui/dash_dialogs.dart';
import 'package:flutter_chan/ui/dash_menu.dart';
import 'package:provider/provider.dart';

/// What boards, threads and their media look like and do.
class BrowsingSettings extends StatelessWidget {
  const BrowsingSettings({super.key});

  static const Map<PostFilterKind, IconData> _postFilterIcons = {
    PostFilterKind.text: CupertinoIcons.text_quote,
    PostFilterKind.name: CupertinoIcons.person_fill,
    PostFilterKind.trip: CupertinoIcons.lock_fill,
    PostFilterKind.country: CupertinoIcons.flag_fill,
  };

  static void _showAddFilter(
    BuildContext context, {
    required String title,
    required String matchedAgainst,
    required ValueChanged<String> onAdd,
  }) {
    final TextEditingController controller = TextEditingController();
    showDashDialog<void>(
      context: context,
      builder: (ctx) => DashDialog(
        title: Text(title),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A plain word matches as a keyword; regex works too. '
              'Matching is case-insensitive against $matchedAgainst.',
            ),
            const SizedBox(height: 12),
            DashDialogField(
              controller: controller,
              placeholder: r'e.g. crypto|ai slop|general',
              isCode: true,
            ),
          ],
        ),
        actions: [
          DashDialogAction(
            isDefaultAction: true,
            onPressed: () {
              onAdd(controller.text);
              controller.clear();
            },
            child: const Text('Add & add another'),
          ),
          DashDialogAction(
            onPressed: () {
              onAdd(controller.text);
              Navigator.of(ctx).pop();
            },
            child: const Text('Add'),
          ),
          DashDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  /// Lets a keyword filter be changed, e.g. to cut one added by holding a
  /// thread down to the words that matter.
  static void _showEditFilter(
    BuildContext context, {
    required String pattern,
    required ValueChanged<String> onSave,
  }) {
    final TextEditingController controller = TextEditingController(
      text: pattern,
    );
    showDashDialog<void>(
      context: context,
      builder: (ctx) => DashDialog(
        title: const Text('Edit filter'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'A plain word matches as a keyword; regex works too. '
              'Clear it to remove the filter.',
            ),
            const SizedBox(height: 12),
            DashDialogField(
              controller: controller,
              placeholder: 'Keyword or regex',
              isCode: true,
            ),
          ],
        ),
        actions: [
          DashDialogAction(
            isDefaultAction: true,
            onPressed: () {
              onSave(controller.text);
              Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
          DashDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);

    return Column(
      children: [
        SettingsGroup(
          title: 'Navigation',
          footer:
              'Off, only a swipe from the left edge of the screen goes back, '
              'so a sideways drag while scrolling stays on the page.',
          children: [
            SettingsRow(
              icon: CupertinoIcons.hand_draw_fill,
              color: const Color(0xFF38BDF8),
              title: 'Swipe anywhere to go back',
              subtitle: 'Swipe right from anywhere on a page',
              trailing: SettingsSwitch(
                value: settings.swipeAnywhereToGoBack.value,
                onChanged: settings.swipeAnywhereToGoBack.set,
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Boards',
          footer:
              'Boards open in this order. To change it for one board, use the '
              'menu on that board.',
          children: [
            DashMenuAnchor(
              menuChildren: [
                for (final sort in Sort.values)
                  DashMenuEntry(
                    title: sort.title,
                    icon: sort.icon,
                    isSelected: settings.boardSort.value == sort,
                    onPressed: () => settings.boardSort.set(sort),
                  ),
              ],
              builder: (context, open) => SettingsRow(
                icon: CupertinoIcons.sort_down,
                color: const Color(0xFFFB923C),
                title: 'Sort by',
                value: settings.boardSort.value.title,
                onTap: open,
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.arrow_up_arrow_down,
              color: const Color(0xFF34D399),
              title: 'Direction',
              trailing: SettingsSegments<SortDirection>(
                value: settings.boardSortDirection.value,
                onChanged: settings.boardSortDirection.set,
                segments: const {
                  SortDirection.desc: 'Desc',
                  SortDirection.asc: 'Asc',
                },
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.square_grid_2x2_fill,
              color: context.accent,
              title: 'View',
              trailing: SettingsSegments<ViewMode>(
                value: settings.boardViewMode.value,
                onChanged: settings.boardViewMode.set,
                segments: const {ViewMode.grid: 'Grid', ViewMode.list: 'List'},
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Threads',
          footer:
              'Nested puts each reply under the post it answers, so you can '
              'fold whole conversations. Flat lists every post in the order '
              'it was posted. Text size is for posts, on top of your '
              "phone's own. Image size is for posts' images and videos: "
              'Small shows just a thumbnail beside the text, and tapping it '
              'opens the full one.',
          children: [
            SettingsRow(
              icon: CupertinoIcons.arrow_down_circle_fill,
              color: const Color(0xFF60A5FA),
              title: 'Auto-scroll to last seen',
              subtitle: 'Open threads where you left them',
              trailing: SettingsSwitch(
                value: settings.autoScrollToLastSeen.value,
                onChanged: settings.autoScrollToLastSeen.set,
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.arrow_turn_left_up,
              color: const Color(0xFF34D399),
              title: 'Jump to quoted posts',
              subtitle:
                  'Tapping a quote goes to the post in the thread, instead of '
                  'showing it over the thread',
              trailing: SettingsSwitch(
                value: settings.quotesJumpToPost.value,
                onChanged: settings.quotesJumpToPost.set,
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.rectangle_split_3x1_fill,
              color: const Color(0xFFF59E0B),
              title: 'Thumbnails in the viewer',
              subtitle:
                  'A row of thumbnails under a picture or video opened full '
                  'screen; tap one to go to it',
              trailing: SettingsSwitch(
                value: settings.viewerThumbnails.value,
                onChanged: settings.viewerThumbnails.set,
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.sidebar_left,
              color: const Color(0xFF38BDF8),
              title: 'Open beside the list',
              subtitle:
                  'When the window is wide enough, like on a tablet; off, '
                  'threads open full screen',
              trailing: SettingsSwitch(
                value: settings.threadsBesideList.value,
                onChanged: settings.threadsBesideList.set,
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.list_bullet_indent,
              color: const Color(0xFFA78BFA),
              title: 'Layout',
              trailing: SettingsSegments<ThreadLayout>(
                value: settings.threadLayout.value,
                onChanged: settings.threadLayout.set,
                segments: const {
                  ThreadLayout.nested: 'Nested',
                  ThreadLayout.flat: 'Flat',
                },
              ),
            ),
            DashMenuAnchor(
              menuChildren: [
                for (final PostTextSize size in PostTextSize.values)
                  DashMenuEntry(
                    title: size.title,
                    isSelected: settings.postTextSize.value == size,
                    onPressed: () => settings.postTextSize.set(size),
                  ),
              ],
              builder: (context, open) => SettingsRow(
                icon: CupertinoIcons.textformat_size,
                color: const Color(0xFFF472B6),
                title: 'Text size',
                value: settings.postTextSize.value.title,
                onTap: open,
              ),
            ),
            DashMenuAnchor(
              menuChildren: [
                for (final PostMediaSize size in PostMediaSize.values)
                  DashMenuEntry(
                    title: size.title,
                    isSelected: settings.postMediaSize.value == size,
                    onPressed: () => settings.postMediaSize.set(size),
                  ),
              ],
              builder: (context, open) => SettingsRow(
                icon: CupertinoIcons.photo_fill,
                color: const Color(0xFF34D399),
                title: 'Image size',
                value: settings.postMediaSize.value.title,
                onTap: open,
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Archives',
          footer:
              'Look in archives, on a thread 4chan has deleted, asks the '
              'archives that keep its board, from the top. They are run by '
              'others; one that is off is never asked. archived.moe can ask '
              'you to complete a check first.',
          children: [
            for (final ThreadArchive archive in threadArchives)
              SettingsRow(
                icon: CupertinoIcons.archivebox_fill,
                color: const Color(0xFF94A3B8),
                title: archive.name,
                subtitle: archive.boardsDescription,
                trailing: SettingsSwitch(
                  value: !settings.archivesOff.value.contains(archive.host),
                  onChanged: (bool on) => settings.archivesOff.set(
                    on
                        ? (Set<String>.of(settings.archivesOff.value)
                            ..remove(archive.host))
                        : <String>{...settings.archivesOff.value, archive.host},
                  ),
                ),
              ),
          ],
        ),
        SettingsGroup(
          title: 'Media',
          children: [
            SettingsRow(
              icon: CupertinoIcons.speaker_slash_fill,
              color: const Color(0xFFF472B6),
              title: 'Start feed videos muted',
              subtitle: 'Videos in the thread feed autoplay without sound',
              trailing: SettingsSwitch(
                value: settings.feedVideosStartMuted.value,
                onChanged: settings.feedVideosStartMuted.set,
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.antenna_radiowaves_left_right,
              color: const Color(0xFF34D399),
              title: 'Data saver',
              subtitle:
                  'Threads show only thumbnails. Images and videos load when '
                  'you open them.',
              trailing: SettingsSwitch(
                value: settings.dataSaver.value,
                onChanged: settings.dataSaver.set,
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.number_square_fill,
              color: const Color(0xFFFBBF24),
              title: "Use 4chan's file names",
              subtitle:
                  'Name files you save or share by their number on 4chan, like '
                  '1700000000000.jpg. Files already saved keep their names.',
              trailing: SettingsSwitch(
                value: settings.serverFileNames.value,
                onChanged: settings.serverFileNames.set,
              ),
            ),
            SettingsRow(
              icon: CupertinoIcons.square_list_fill,
              color: const Color(0xFFA78BFA),
              title: 'Ask for a list when saving',
              subtitle:
                  'Saving from a thread asks where to put it: Saved only, one '
                  'of your lists, or a new one.',
              trailing: SettingsSwitch(
                value: settings.askListOnSave.value,
                onChanged: settings.askListOnSave.set,
              ),
            ),
            // iPhone saves to the Photos library, which has no folders.
            if (defaultTargetPlatform == TargetPlatform.android) ...[
              _DownloadFolderRow(settings: settings),
              SettingsRow(
                icon: CupertinoIcons.folder_fill,
                color: const Color(0xFF60A5FA),
                title: 'A folder per thread',
                subtitle:
                    'Save to Photos from a thread puts its files in a folder '
                    'named after it, like "123456 - Subject".',
                trailing: SettingsSwitch(
                  value: settings.folderPerThread.value,
                  onChanged: settings.folderPerThread.set,
                ),
              ),
            ],
          ],
        ),
        SettingsGroup(
          title: 'Hidden threads',
          footer:
              'Matching is case-insensitive against the thread title and '
              'comment, in boards, the feed and search. Invalid regex is '
              'treated as a plain keyword. Tap a filter to edit it.',
          children: [
            if (settings.hiddenThreadPatterns.isNotEmpty)
              SettingsRow(
                icon: CupertinoIcons.line_horizontal_3_decrease,
                color: DashColors.danger,
                title: 'Hide matching threads',
                subtitle:
                    'When off, they show faded, to check what the '
                    'filters catch',
                trailing: SettingsSwitch(
                  value: settings.hideFilteredThreads.value,
                  onChanged: settings.hideFilteredThreads.set,
                ),
              ),
            for (final String pattern in settings.hiddenThreadPatterns)
              SettingsRow(
                icon: CupertinoIcons.eye_slash_fill,
                color: DashColors.danger,
                title: pattern,
                onTap: () => _showEditFilter(
                  context,
                  pattern: pattern,
                  onSave: (String edited) =>
                      settings.editHiddenThreadPattern(pattern, edited),
                ),
                trailing: _RemoveButton(
                  label: 'Remove $pattern',
                  onTap: () => settings.removeHiddenThreadPattern(pattern),
                ),
              ),
            SettingsRow(
              icon: CupertinoIcons.add_circled_solid,
              color: context.accent,
              title: 'Add filter',
              subtitle: 'Keyword or regex',
              onTap: () => _showAddFilter(
                context,
                title: 'Hide threads matching',
                matchedAgainst: 'the thread title and comment',
                onAdd: settings.addHiddenThreadPattern,
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Highlighted threads',
          footer:
              'Threads matching a highlight are outlined and listed first on '
              'boards and in the feed. Matching works like the hidden '
              'threads above. Tap a highlight to edit it.',
          children: [
            for (final String pattern in settings.highlightThreadPatterns)
              SettingsRow(
                icon: CupertinoIcons.star_fill,
                color: context.accent,
                title: pattern,
                onTap: () => _showEditFilter(
                  context,
                  pattern: pattern,
                  onSave: (String edited) =>
                      settings.editHighlightPattern(pattern, edited),
                ),
                trailing: _RemoveButton(
                  label: 'Remove $pattern',
                  onTap: () => settings.removeHighlightPattern(pattern),
                ),
              ),
            SettingsRow(
              icon: CupertinoIcons.add_circled_solid,
              color: context.accent,
              title: 'Add highlight',
              subtitle: 'Keyword or regex',
              onTap: () => _showAddFilter(
                context,
                title: 'Highlight threads matching',
                matchedAgainst: 'the thread title and comment',
                onAdd: settings.addHighlightPattern,
              ),
            ),
          ],
        ),
        SettingsGroup(
          title: 'Hidden posts',
          footer:
              'Hides replies in every thread, by their title and text. Hold a '
              "post to hide it, or its poster's posts by ID, name or country. "
              'Tap a hidden post to see it anyway, or a keyword filter to '
              'edit it.',
          children: [
            for (final PostFilter filter in settings.postFilters)
              SettingsRow(
                icon: _postFilterIcons[filter.kind]!,
                color: DashColors.danger,
                title: filter.label,
                // Names, tripcodes and countries match exactly: cut down,
                // they'd match nothing.
                onTap: filter.kind == PostFilterKind.text
                    ? () => _showEditFilter(
                        context,
                        pattern: filter.value,
                        onSave: (String edited) =>
                            settings.editPostFilter(filter, edited),
                      )
                    : null,
                trailing: _RemoveButton(
                  label: 'Remove ${filter.label}',
                  onTap: () => settings.removePostFilter(filter),
                ),
              ),
            SettingsRow(
              icon: CupertinoIcons.add_circled_solid,
              color: context.accent,
              title: 'Add filter',
              subtitle: 'Keyword or regex',
              onTap: () => _showAddFilter(
                context,
                title: 'Hide posts matching',
                matchedAgainst: "each reply's title and text",
                onAdd: (String text) => settings.addPostFilter(
                  PostFilter(PostFilterKind.text, text),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Where Save to Photos puts files on Android: tapped, Android's folder
/// picker chooses another; its x goes back to Pictures and Movies.
class _DownloadFolderRow extends StatelessWidget {
  const _DownloadFolderRow({required this.settings});

  final SettingsProvider settings;

  Future<void> _choose() async {
    final String? picked = await pickDownloadFolder();
    if (picked == null) {
      return;
    }
    final String before = settings.downloadFolder.value;
    await settings.downloadFolder.set(picked);
    if (before.isNotEmpty && before != picked) {
      await forgetDownloadFolder(before);
    }
  }

  Future<void> _reset() async {
    final String before = settings.downloadFolder.value;
    await settings.downloadFolder.set('');
    await forgetDownloadFolder(before);
  }

  @override
  Widget build(BuildContext context) {
    final String folder = settings.downloadFolder.value;
    return SettingsRow(
      icon: CupertinoIcons.arrow_down_doc_fill,
      color: const Color(0xFF38BDF8),
      title: 'Download folder',
      subtitle: folder.isEmpty
          ? 'Save to Photos puts files in Pictures and Movies. Tap to choose '
                'a folder.'
          : 'Save to Photos puts files in ${downloadFolderLabel(folder)}.',
      trailing: folder.isEmpty
          ? null
          : _RemoveButton(label: 'Use Pictures and Movies', onTap: _reset),
      onTap: _choose,
    );
  }
}

/// Takes a filter off the list.
class _RemoveButton extends StatelessWidget {
  const _RemoveButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(
          CupertinoIcons.xmark_circle_fill,
          size: 20,
          color: CupertinoColors.systemGrey,
          semanticLabel: label,
        ),
      ),
    );
  }
}
