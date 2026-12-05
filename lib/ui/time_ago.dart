/// How long ago [at] was, as "5 min ago", or [short], as "5m ago".
String timeAgo(DateTime at, {bool short = false}) {
  final Duration ago = DateTime.now().difference(at);
  if (ago.inMinutes < 1) {
    return 'just now';
  }
  if (ago.inHours < 1) {
    return short ? '${ago.inMinutes}m ago' : '${ago.inMinutes} min ago';
  }
  if (ago.inDays < 1) {
    return short ? '${ago.inHours}h ago' : '${ago.inHours} h ago';
  }
  if (short) {
    return '${ago.inDays}d ago';
  }
  return ago.inDays == 1 ? '1 day ago' : '${ago.inDays} days ago';
}
