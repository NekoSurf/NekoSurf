import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/history/watched_posts_model.dart';
import 'package:flutter_chan/saved/photos_record.dart';
import 'package:flutter_chan/saved/post_media_actions.dart';
import 'package:flutter_chan/saved/saved_attachments_model.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/thread/post_hiding.dart';
import 'package:flutter_chan/thread/posts_by_id_page.dart';
import 'package:flutter_chan/thread/reply_sheet.dart';
import 'package:flutter_chan/thread/thread_posts.dart';
import 'package:flutter_chan/ui/back_swipe_route.dart';
import 'package:flutter_chan/ui/dash_menu.dart';
import 'package:flutter_chan/ui/toast.dart';
import 'package:provider/provider.dart';

/// How much of a post's text a filter made from it keeps: copied text starts
/// the same, so that's enough to catch it.
const int _textFilterLength = 80;

/// What holding [post] offers: saving or sharing its file, replying to it on
/// 4chan's page, the other posts by its ID, and hiding it or posts like
/// it, or its whole conversation, or no longer hiding them. [anchor] is the post, which lifts off the
/// page as [preview] builds it, with the menu under it.
///
/// Completes once the menu has gone.
Future<void> showPostMenu(
  BuildContext anchor, {
  required Post post,
  required ThreadPosts thread,
  required WidgetBuilder preview,
}) {
  final SettingsProvider settings = Provider.of<SettingsProvider>(
    anchor,
    listen: false,
  );
  final WatchedPostsProvider watched = Provider.of<WatchedPostsProvider>(
    anchor,
    listen: false,
  );
  final memory = watched.threadMemory(thread.number);
  final String? id = post.id;
  final String? trip = post.trip;
  final String? name = post.name == null || post.posterName == 'Anonymous'
      ? null
      : post.posterName;
  final String? country = post.countryName;
  final String text = post.commentText.characters
      .take(_textFilterLength)
      .toString();

  DashMenuEntry filterEntry(PostFilter filter, String what, IconData icon) {
    final bool isOn = settings.postFilters.contains(filter);
    return DashMenuEntry(
      title: '${isOn ? 'Stop hiding' : 'Hide'} $what',
      icon: isOn ? CupertinoIcons.eye : icon,
      onPressed: () {
        if (isOn) {
          settings.removePostFilter(filter);
        } else {
          showToast(anchor, 'Hidden in every thread');
          settings.addPostFilter(filter);
        }
      },
    );
  }

  final bool isPostHidden = memory?.hiddenPosts.contains(post.no) ?? false;
  // Hidden with the conversation it's in, it stops with that.
  final Set<int> hiddenConversations = PostHiding.of(
    memory,
    filters: const <PostFilter>[],
  ).conversationsOf(post.no, thread.quotes);
  final bool hasReplies = (thread.replyCounts[post.no] ?? 0) > 0;
  final bool isIdHidden =
      id != null && (memory?.hiddenIds.contains(id) ?? false);
  final int idPosts = id == null ? 0 : thread.postsById[id]?.length ?? 0;
  final bool isSaved =
      post.hasFile &&
      (Provider.of<SavedAttachmentsProvider?>(
            anchor,
            listen: false,
          )?.contains(post.uploadId) ??
          false);
  final bool inPhotos =
      post.hasFile &&
      (Provider.of<PhotosRecord?>(
            anchor,
            listen: false,
          )?.contains(post.uploadId) ??
          false);

  return showLiftedMenu(
    anchor,
    preview: preview,
    entries: [
      if (post.hasFile) ...[
        if (isSaved)
          DashMenuEntry(
            title: 'Remove from Saved',
            icon: CupertinoIcons.trash,
            onPressed: () => removeSavedPostMedia(anchor, post),
          )
        else
          DashMenuEntry(
            title: 'Save',
            icon: CupertinoIcons.add_circled,
            onPressed: () => savePostMedia(anchor, anchor, post, toast: true),
          ),
        DashMenuEntry(
          title: inPhotos ? 'In Photos, save again' : 'Save to Photos',
          icon: inPhotos
              ? CupertinoIcons.checkmark_circle
              : CupertinoIcons.arrow_down_to_line,
          onPressed: () => savePostToPhotos(
            anchor,
            post,
            threadFolder: threadFolderOf(thread),
          ),
        ),
        DashMenuEntry(
          title: 'Share',
          icon: CupertinoIcons.share,
          onPressed: () => sharePostMedia(anchor, anchor, post),
        ),
        const DashMenuDivider(),
      ],
      DashMenuEntry(
        title: 'Reply',
        icon: CupertinoIcons.arrowshape_turn_up_left,
        onPressed: () => showReplySheet(
          anchor,
          board: thread.board,
          thread: thread.number,
          post: post.no,
        ),
      ),
      if (id != null)
        DashMenuEntry(
          title: idPosts == 1
              ? '1 post by this ID'
              : '$idPosts posts by this ID',
          icon: CupertinoIcons.person_crop_circle,
          onPressed: () => Navigator.of(anchor).push(
            BackSwipePageRoute<void>(
              builder: (_) => PostsByIdPage(id: id, thread: thread),
            ),
          ),
        ),
      // The opening post is the thread: that's hidden from its board.
      if (post.no != thread.number)
        DashMenuEntry(
          title: isPostHidden ? 'Stop hiding this post' : 'Hide this post',
          icon: isPostHidden ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
          onPressed: () {
            if (!isPostHidden) {
              showToast(anchor, 'Hidden in this thread');
            }
            watched.setPostHidden(
              thread.number,
              post.no,
              hidden: !isPostHidden,
            );
          },
        ),
      if (hiddenConversations.isNotEmpty)
        DashMenuEntry(
          title: 'Stop hiding conversation',
          icon: CupertinoIcons.eye,
          onPressed: () =>
              watched.showConversations(thread.number, hiddenConversations),
        )
      else if (post.no != thread.number && hasReplies)
        DashMenuEntry(
          title: 'Hide conversation',
          icon: CupertinoIcons.bubble_left_bubble_right,
          onPressed: () {
            showToast(anchor, 'Hidden with every reply to it');
            watched.hideConversation(thread.number, post.no);
          },
        ),
      if (id != null)
        DashMenuEntry(
          title: '${isIdHidden ? 'Stop hiding' : 'Hide'} ID:$id',
          icon: isIdHidden
              ? CupertinoIcons.eye
              : CupertinoIcons.person_crop_circle_badge_xmark,
          onPressed: () {
            if (!isIdHidden) {
              showToast(anchor, 'Hidden in this thread');
            }
            watched.setIdHidden(thread.number, id, hidden: !isIdHidden);
          },
        ),
      if (trip != null)
        filterEntry(
          PostFilter(PostFilterKind.trip, trip),
          'posts by $trip',
          CupertinoIcons.person_badge_minus,
        )
      else if (name != null)
        filterEntry(
          PostFilter(PostFilterKind.name, name),
          'posts by $name',
          CupertinoIcons.person_badge_minus,
        ),
      if (country != null)
        filterEntry(
          PostFilter(PostFilterKind.country, country),
          'posts from $country',
          CupertinoIcons.flag_slash,
        ),
      if (text.isNotEmpty)
        filterEntry(
          PostFilter(PostFilterKind.text, RegExp.escape(text)),
          'posts with this text',
          CupertinoIcons.text_badge_xmark,
        ),
    ],
  );
}
