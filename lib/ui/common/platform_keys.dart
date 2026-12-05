import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keyboard conventions per platform: on macOS the shortcuts use ⌘ (Command)
/// where Linux and Windows use Ctrl.
///
/// Reads [defaultTargetPlatform], so tests can switch it with
/// `debugDefaultTargetPlatformOverride`.
bool get isMacOS => defaultTargetPlatform == TargetPlatform.macOS;

/// Ctrl on Linux / Windows, ⌘ on macOS.
bool get isPrimaryModifierPressed {
  final hk = HardwareKeyboard.instance;
  return isMacOS ? hk.isMetaPressed : hk.isControlPressed;
}

/// Only the primary modifier (no Shift, Alt or the other of Ctrl / ⌘).
bool get isOnlyPrimaryModifierPressed {
  final hk = HardwareKeyboard.instance;
  if (hk.isShiftPressed || hk.isAltPressed) return false;
  return isMacOS
      ? hk.isMetaPressed && !hk.isControlPressed
      : hk.isControlPressed && !hk.isMetaPressed;
}

/// Modifier for "additive" clicks (add lines to a selection, open
/// side by side, references…). Both are accepted everywhere: ⌘ is the Mac
/// convention, and Ctrl still works on Linux / Windows keyboards with ⌘.
bool get isAdditiveClickModifierPressed {
  final hk = HardwareKeyboard.instance;
  return hk.isControlPressed || hk.isMetaPressed;
}

/// `Ctrl+<key>` / `⌘<key>` activator.
SingleActivator primaryActivator(LogicalKeyboardKey key, {bool shift = false}) =>
    SingleActivator(key, control: !isMacOS, meta: isMacOS, shift: shift);

/// `Ctrl+F` on Linux / Windows, `⌘F` on macOS.
String shortcutLabel(String key) => isMacOS ? '⌘$key' : 'Ctrl+$key';

/// `Ctrl+clic` / `⌘+clic`.
String get additiveClickLabel => isMacOS ? '⌘+clic' : 'Ctrl+clic';
