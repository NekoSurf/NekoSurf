import 'package:flutter/cupertino.dart';
import 'package:flutter_chan/board/favorite_model.dart';
import 'package:flutter_chan/board/thread_order.dart';
import 'package:flutter_chan/board/thread_views.dart';
import 'package:flutter_chan/chan/api.dart';
import 'package:flutter_chan/chan/catalog.dart';
import 'package:flutter_chan/chan/post.dart';
import 'package:flutter_chan/settings/settings_model.dart';
import 'package:flutter_chan/ui/dash_scaffold.dart';
import 'package:flutter_chan/ui/empty_state.dart';
import 'package:flutter_chan/ui/master_detail.dart';
import 'package:flutter_chan/ui/reload.dart';
import 'package:provider/provider.dart';

class FeedPage extends StatefulWidget {
  const FeedPage({super.key});

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> with ThreadOrder<FeedPage> {
  List<Post> _threads = [];
  bool _isLoading = true;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _loadFeed();
  }

  @override
  void onOrderChanged() {
    _threads = sortThreads(_threads, sort, sortDirection);
  }

  Future<void> _loadFeed() async {
    final SettingsProvider settings = Provider.of<SettingsProvider>(
      context,
      listen: false,
    );
    final List<String> boards = [
      for (final String board in Provider.of<FavoriteProvider>(
        context,
        listen: false,
      ).boards)
        if (!settings.hidesBoard(board)) board,
    ];

    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    final List<Post>? threads = await fetchCatalogs(boards);

    if (!mounted) {
      return;
    }

    setState(() {
      _threads = sortThreads(threads ?? <Post>[], sort, sortDirection);
      _isLoading = false;
      _hasError = threads == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final int boardCount = Provider.of<FavoriteProvider>(
      context,
    ).boards.where((board) => !settings.hidesBoard(board)).length;
    final List<Post> visibleThreads = highlightedFirst(
      _threads
          .where(
            (Post post) =>
                settings.isThreadListed(post) &&
                !settings.hidesBoard(post.board),
          )
          .toList(),
      settings.isThreadHighlighted,
    );

    return MasterDetail(
      master: DashScaffold(
        title: 'Feed',
        subtitle: _isLoading && _threads.isEmpty
            ? 'From $boardCount favorite ${boardCount == 1 ? 'board' : 'boards'}'
            : '${visibleThreads.length} '
                  '${visibleThreads.length == 1 ? 'thread' : 'threads'} from '
                  '$boardCount ${boardCount == 1 ? 'board' : 'boards'}',
        readable: settings.boardViewMode.value == ViewMode.list,
        onRefresh: _loadFeed,
        actions: [const ViewModeButton(), sortMenu(settings)],
        slivers: [
          if (_isLoading && _threads.isEmpty)
            const SliverFillRemaining(
              child: Center(child: CupertinoActivityIndicator()),
            )
          else if (_hasError)
            SliverFillRemaining(child: ReloadWidget(onReload: _loadFeed))
          else if (visibleThreads.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: DashEmptyState(
                icon: CupertinoIcons.rectangle_stack,
                title: 'No threads to show',
                message:
                    'Your favorite boards have none right now, or your '
                    'filters hide them all.',
                actionLabel: 'Refresh',
                actionIcon: CupertinoIcons.arrow_clockwise,
                onAction: _loadFeed,
              ),
            )
          else
            ThreadsView(
              threads: visibleThreads,
              grid: settings.boardViewMode.value == ViewMode.grid,
              showBoard: true,
              isDimmed: settings.matchesThreadFilter,
            ),
        ],
      ),
    );
  }
}
