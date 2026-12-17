import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// [key] with ⌘ (an iPad's keyboard) or Ctrl (an Android tablet's).
List<SingleActivator> withCommand(
  LogicalKeyboardKey key, {
  bool shift = false,
}) => [
  SingleActivator(key, meta: true, shift: shift),
  SingleActivator(key, control: true, shift: shift),
];

/// [bindings], each for every activator its key list holds.
Map<ShortcutActivator, VoidCallback> keyBindings(
  Map<List<ShortcutActivator>, VoidCallback> bindings,
) => {
  for (final MapEntry<List<ShortcutActivator>, VoidCallback> binding
      in bindings.entries)
    for (final ShortcutActivator activator in binding.key)
      activator: binding.value,
};

/// Whether the keyboard's focus is in a text field, which keys are typed
/// into.
bool get isTyping {
  final BuildContext? context = FocusManager.instance.primaryFocus?.context;
  return context != null &&
      (context.widget is EditableText ||
          context.findAncestorWidgetOfExactType<EditableText>() != null);
}

/// Whether [activator] still applies while typing in a text field: only
/// with ⌘ or Ctrl, so letters and arrows reach the field.
bool _whileTyping(ShortcutActivator activator) =>
    activator is SingleActivator && (activator.meta || activator.control);

/// A hardware keyboard's shortcuts for a page, while it's the one in front:
/// it takes the keyboard's focus when it's shown, and keys a page doesn't
/// use go on to the app's (see [AppKeys]). While typing in one of its text
/// fields, only those with ⌘ or Ctrl apply.
class PageKeys extends StatelessWidget {
  const PageKeys({super.key, required this.bindings, required this.child});

  final Map<ShortcutActivator, VoidCallback> bindings;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyUpEvent) {
          return KeyEventResult.ignored;
        }
        final bool typing = isTyping;
        for (final MapEntry<ShortcutActivator, VoidCallback> binding
            in bindings.entries) {
          if ((!typing || _whileTyping(binding.key)) &&
              binding.key.accepts(event, HardwareKeyboard.instance)) {
            binding.value();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }
}

/// The shortcuts every page has: Esc, ⌘W or ⌘[ go back, as the back icon
/// does, from the pane in front first. In a text field, Esc leaves it.
class AppKeys extends StatelessWidget {
  const AppKeys({super.key, required this.child});

  final Widget child;

  static void goBack() {
    final FocusNode? focus = FocusManager.instance.primaryFocus;
    final BuildContext? context = focus?.context;
    if (focus == null || context == null) {
      return;
    }
    if (isTyping) {
      focus.unfocus();
      return;
    }
    // The innermost navigator that has something to go back to: a pane's,
    // then the app's.
    NavigatorState? navigator = Navigator.maybeOf(context);
    while (navigator != null && !navigator.canPop()) {
      navigator = navigator.context.findAncestorStateOfType<NavigatorState>();
    }
    navigator?.maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: keyBindings({
        [const SingleActivator(LogicalKeyboardKey.escape)]: goBack,
        withCommand(LogicalKeyboardKey.keyW): goBack,
        withCommand(LogicalKeyboardKey.bracketLeft): goBack,
      }),
      child: child,
    );
  }
}
