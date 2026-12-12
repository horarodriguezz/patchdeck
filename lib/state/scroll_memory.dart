import 'dart:collection';

import 'package:flutter/widgets.dart';

/// Last scroll offset of each scrollable of the workspace, by key (e.g.
/// `diff/<patchId>`, `file/<path>`), so a view that is closed and shown again
/// comes back where it was.
///
/// Nothing is recorded while scrolling: a [RememberedScrollController] writes
/// its offset once, when its scrollable goes away (the view is closed or
/// covered by another one that replaces it), and reads it back when the view
/// is built again. View state: not saved with the review.
class ScrollMemory {
  ScrollMemory({this.capacity = 200});

  /// Most keys kept; the least recently saved ones are dropped first.
  final int capacity;
  final LinkedHashMap<String, double> _offsets = LinkedHashMap();

  /// Saved offset of [key] (0 when there is none).
  double offset(String key) => _offsets[key] ?? 0;

  void save(String key, double offset) {
    _offsets.remove(key);
    _offsets[key] = offset;
    while (_offsets.length > capacity) {
      _offsets.remove(_offsets.keys.first);
    }
  }

  void forget(String key) => _offsets.remove(key);

  // Keys of the workspace's scrollables.
  static String diffKey(String patchId) => 'diff/$patchId';
  static const String panesKey = 'panes';
  static String fileKey(String path) => 'file/$path';
  static String fileColumnKey(String path) => 'file-h/$path';
  static String referencesKey(String commentId) => 'references/$commentId';
  static const String finalizeKey = 'finalize';
}

/// A [ScrollController] that starts at the offset [memory] has for [key] and
/// stores its offset there when its scrollable is disposed. Costs nothing
/// while scrolling.
class RememberedScrollController extends ScrollController {
  RememberedScrollController(this.memory, this.key, {super.debugLabel}) : super(keepScrollOffset: false);

  final ScrollMemory memory;
  final String key;

  @override
  double get initialScrollOffset => memory.offset(key);

  @override
  void detach(ScrollPosition position) {
    if (position.hasPixels) memory.save(key, position.pixels);
    super.detach(position);
  }
}

/// Gives [builder] a [RememberedScrollController] for [memoryKey] and owns
/// it: for stateless views. Rebuild it under a new key (widget key) when
/// [memoryKey] changes, so the old offset is saved and the new one restored.
class RememberedScroll extends StatefulWidget {
  const RememberedScroll({super.key, required this.memory, required this.memoryKey, required this.builder});

  final ScrollMemory memory;
  final String memoryKey;
  final Widget Function(BuildContext context, ScrollController controller) builder;

  @override
  State<RememberedScroll> createState() => _RememberedScrollState();
}

class _RememberedScrollState extends State<RememberedScroll> {
  late final ScrollController _controller = RememberedScrollController(widget.memory, widget.memoryKey);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}
