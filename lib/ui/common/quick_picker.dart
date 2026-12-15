import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One entry of [showQuickPicker]: a `/`-separated path and an optional
/// note shown at the end of its row (e.g. "+12 −3").
class QuickPickItem {
  const QuickPickItem(this.path, {this.trailing});
  final String path;
  final String? trailing;
}

/// Indices of the [paths] that contain every word of [query]
/// (case-insensitive), best first: the file name starting with the last
/// word, then containing it, then shorter paths. With no words, the first
/// [limit] in their order.
List<int> filterPathIndices(List<String> paths, String query, {int limit = 200}) {
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return [for (var i = 0; i < math.min(limit, paths.length); i++) i];
  final last = words.last;
  final hits = <(int, int)>[];
  for (var i = 0; i < paths.length; i++) {
    final lower = paths[i].toLowerCase();
    if (!words.every(lower.contains)) continue;
    final name = lower.substring(lower.lastIndexOf('/') + 1);
    final rank = name.startsWith(last)
        ? 0
        : name.contains(last)
        ? 1
        : 2;
    hits.add((rank, i));
  }
  hits.sort((a, b) {
    if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
    final pa = paths[a.$2], pb = paths[b.$2];
    if (pa.length != pb.length) return pa.length.compareTo(pb.length);
    return pa.compareTo(pb);
  });
  return [for (final h in hits.take(limit)) h.$2];
}

/// Spotlight-like "Ir a archivo": a wide box in the middle of the window,
/// type to filter, arrows to move, Enter to open, Esc to close. Paths are
/// never cut: a long one wraps. Returns the index of the chosen item.
Future<int?> showQuickPicker(
  BuildContext context, {
  required Future<List<QuickPickItem>> items,
  required String hint,
}) => showDialog<int>(
  context: context,
  barrierColor: Colors.black38,
  builder: (_) => QuickPicker(items: items, hint: hint),
);

class QuickPicker extends StatefulWidget {
  const QuickPicker({super.key, required this.items, required this.hint});
  final Future<List<QuickPickItem>> items;
  final String hint;

  /// Fixed width (narrower only when the window is), so the box doesn't
  /// change size while typing.
  static const double width = 820;

  @override
  State<QuickPicker> createState() => _QuickPickerState();
}

class _QuickPickerState extends State<QuickPicker> {
  final TextEditingController _text = TextEditingController();
  final ScrollController _scroll = ScrollController();
  int _index = 0;

  /// Indices into the items, as listed.
  List<int> _shown = const [];
  List<GlobalKey> _keys = const [];
  bool _picked = false;

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _move(int d) {
    if (_shown.isEmpty) return;
    setState(() => _index = (_index + d).clamp(0, _shown.length - 1));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _index < _keys.length ? _keys[_index].currentContext : null;
      if (ctx == null || !ctx.mounted) return;
      Scrollable.ensureVisible(
        ctx,
        alignmentPolicy: d > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
    });
  }

  /// Enter can arrive both as a shortcut and as the field's submit: pop once.
  void _pick([int? i]) {
    final k = i ?? _index;
    if (_picked || k < 0 || k >= _shown.length) return;
    _picked = true;
    Navigator.of(context).pop(_shown[k]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final screen = MediaQuery.sizeOf(context);
    return Dialog(
      alignment: Alignment.center,
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: QuickPicker.width,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: math.min(520, screen.height * 0.7)),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
              const SingleActivator(LogicalKeyboardKey.pageDown): () => _move(10),
              const SingleActivator(LogicalKeyboardKey.pageUp): () => _move(-10),
              const SingleActivator(LogicalKeyboardKey.enter): _pick,
              const SingleActivator(LogicalKeyboardKey.numpadEnter): _pick,
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: TextField(
                    controller: _text,
                    autofocus: true,
                    style: const TextStyle(fontSize: 17),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: widget.hint,
                      prefixIcon: Icon(Icons.search, size: 22, color: muted),
                      prefixIconConstraints: const BoxConstraints(minWidth: 36),
                      border: InputBorder.none,
                    ),
                    onChanged: (_) => setState(() => _index = 0),
                    onSubmitted: (_) => _pick(),
                  ),
                ),
                Divider(height: 1, color: theme.dividerColor),
                Flexible(
                  child: FutureBuilder<List<QuickPickItem>>(
                    future: widget.items,
                    builder: (context, snap) {
                      final all = snap.data;
                      if (all == null) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                          ),
                        );
                      }
                      _shown = filterPathIndices([for (final it in all) it.path], _text.text);
                      if (_keys.length != _shown.length) _keys = [for (final _ in _shown) GlobalKey()];
                      if (_index >= _shown.length) _index = math.max(0, _shown.length - 1);
                      if (_shown.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text('Ningún archivo coincide', style: TextStyle(color: muted, fontSize: 13)),
                        );
                      }
                      // At most a few hundred rows: build them all, so any
                      // row can be scrolled into view by its key.
                      return SingleChildScrollView(
                        controller: _scroll,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [for (var i = 0; i < _shown.length; i++) _row(theme, muted, all[_shown[i]], i)],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(ThemeData theme, Color muted, QuickPickItem item, int i) {
    final rel = item.path;
    final slash = rel.lastIndexOf('/');
    final name = rel.substring(slash + 1);
    final dir = slash < 0 ? '' : rel.substring(0, slash);
    final selected = i == _index;
    return Padding(
      key: _keys[i],
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Material(
        color: selected ? theme.colorScheme.primary.withValues(alpha: 0.16) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => _pick(i),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(Icons.insert_drive_file_outlined, size: 16, color: muted),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (dir.isNotEmpty)
                            TextSpan(
                              text: '   $dir',
                              style: TextStyle(color: muted, fontSize: 12),
                            ),
                        ],
                      ),
                      softWrap: true,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                  if (item.trailing != null) ...[
                    const SizedBox(width: 12),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(item.trailing!, style: TextStyle(fontSize: 11.5, color: muted)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
