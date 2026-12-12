import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../diagrams/diagram_common.dart';
import '../../diagrams/flowchart.dart';
import '../../diagrams/sequence.dart';
import '../../models/diagram.dart';
import 'diagram_painters.dart';

/// A parsed and laid out diagram, ready to paint.
class RenderedDiagram {
  RenderedDiagram._(this.size, this.issues, this._paint);

  factory RenderedDiagram.of(String source, MeasureText measure) {
    switch (diagramKindOf(source)) {
      case DiagramKind.flowchart:
        final fc = parseFlowchart(source);
        final l = layoutFlowchart(fc, measure);
        return RenderedDiagram._(l.size, fc.issues, (p) => FlowchartPainter(l, p));
      case DiagramKind.sequence:
        final sd = parseSequence(source);
        final l = layoutSequence(sd, measure);
        return RenderedDiagram._(l.size, sd.issues, (p) => SequencePainter(l, p));
      case DiagramKind.unknown:
        return RenderedDiagram._(Size.zero, [
          DiagramIssue(
            1,
            source.trim().isEmpty
                ? 'El diagrama está vacío'
                : 'La primera línea debe ser "flowchart TD" (o graph LR, …) o "sequenceDiagram"',
          ),
        ], null);
    }
  }

  final Size size;
  final List<DiagramIssue> issues;
  final CustomPainter Function(DiagramPalette)? _paint;
  CustomPainter? _painter;
  DiagramPalette? _painterPalette;

  bool get isEmpty => _paint == null || size.isEmpty;

  /// The same painter while the palette doesn't change, so rebuilds don't
  /// repaint the diagram.
  CustomPainter painter(DiagramPalette p) {
    if (_painter == null || _painterPalette != p) {
      _painter = _paint!(p);
      _painterPalette = p;
    }
    return _painter!;
  }
}

/// Pan (drag), zoom (wheel / pinch / buttons) and "fit" over a diagram.
/// Problems in the source are listed at the bottom; whatever parsed is still
/// drawn.
///
/// Panning and zooming only move the painted layer: nothing here rebuilds
/// with the transform except the zoom percentage. A new source (typing,
/// or the MCP server rewriting it) is laid out once it stops changing for
/// [relayoutDelay]; meanwhile the previous drawing stays.
class DiagramViewport extends StatefulWidget {
  const DiagramViewport({super.key, required this.source, required this.fitSignal});

  final String source;

  /// Changing it fits the diagram to the view again.
  final int fitSignal;

  static const Duration relayoutDelay = Duration(milliseconds: 150);

  @override
  State<DiagramViewport> createState() => _DiagramViewportState();
}

class _DiagramViewportState extends State<DiagramViewport> {
  final TransformationController _transform = TransformationController();
  TextMeasurer? _measure;
  RenderedDiagram? _rendered;
  String? _renderedSource;
  Size? _viewport;
  bool _needsFit = true;
  bool _showIssues = false;

  /// The source to lay out once it settles (see [DiagramViewport.relayoutDelay]).
  String? _pendingSource;
  Timer? _relayout;

  @override
  void didUpdateWidget(DiagramViewport old) {
    super.didUpdateWidget(old);
    if (old.fitSignal != widget.fitSignal) _needsFit = true;
    if (old.source != widget.source && _rendered != null) {
      _relayout?.cancel();
      _relayout = Timer(DiagramViewport.relayoutDelay, () {
        if (mounted) setState(() => _pendingSource = null);
      });
      _pendingSource = widget.source;
    }
  }

  @override
  void dispose() {
    _relayout?.cancel();
    _transform.dispose();
    super.dispose();
  }

  RenderedDiagram _render(DiagramFonts fonts) {
    // A different UI font changes every size: measure and lay out again.
    if (_measure?.fonts != fonts) {
      _measure = TextMeasurer(fonts);
      _rendered = null;
    }
    // While the source keeps changing, keep the last drawing.
    if (_rendered == null || (_renderedSource != widget.source && _pendingSource == null)) {
      final wasEmpty = _rendered?.isEmpty ?? true;
      try {
        _rendered = RenderedDiagram.of(widget.source, _measure!.call);
      } catch (e) {
        _rendered = RenderedDiagram._(Size.zero, [DiagramIssue(1, 'No se pudo dibujar: $e')], null);
      }
      _renderedSource = widget.source;
      // The first time something can be drawn, fit it.
      if (wasEmpty && !_rendered!.isEmpty) _needsFit = true;
    }
    return _rendered!;
  }

  double get _scale => _transform.value.getMaxScaleOnAxis();

  void _fit(Size view, Size content) {
    if (content.isEmpty || view.isEmpty) return;
    final s = math.min(1.25, math.min((view.width - 32) / content.width, (view.height - 32) / content.height));
    final scale = s.clamp(0.1, 1.25).toDouble();
    final dx = (view.width - content.width * scale) / 2;
    final dy = math.max(16.0, (view.height - content.height * scale) / 2);
    _transform.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _zoom(double factor) {
    final view = _viewport;
    if (view == null) return;
    final s = _scale;
    final target = (s * factor).clamp(0.1, 5.0);
    final f = target / s;
    final c = Offset(view.width / 2, view.height / 2);
    _transform.value = Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(f, f, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1)
      ..multiply(_transform.value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = DiagramPalette.of(theme);
    final r = _render(palette.fonts);
    return LayoutBuilder(
      builder: (context, c) {
        final view = Size(c.maxWidth, c.maxHeight);
        _viewport = view;
        if (_needsFit && !r.isEmpty) {
          _needsFit = false;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _fit(view, r.size);
          });
        }
        return Stack(
          children: [
            Positioned.fill(
              child: r.isEmpty
                  ? const SizedBox.shrink()
                  : InteractiveViewer(
                      transformationController: _transform,
                      constrained: false,
                      boundaryMargin: const EdgeInsets.all(double.infinity),
                      minScale: 0.1,
                      maxScale: 5,
                      child: SizedBox.fromSize(
                        size: r.size,
                        child: RepaintBoundary(child: CustomPaint(painter: r.painter(palette))),
                      ),
                    ),
            ),
            if (r.isEmpty && r.issues.isEmpty)
              Center(
                child: Text('Nada que dibujar', style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
              ),
            Positioned(
              right: 12,
              bottom: 12,
              // The only thing that follows the transform.
              child: ListenableBuilder(
                listenable: _transform,
                builder: (context, _) => _ZoomControls(
                  scale: _scale,
                  enabled: !r.isEmpty,
                  onZoomIn: () => _zoom(1.25),
                  onZoomOut: () => _zoom(1 / 1.25),
                  onFit: () => _fit(view, r.size),
                ),
              ),
            ),
            if (r.issues.isNotEmpty)
              Positioned(
                left: 12,
                bottom: 12,
                right: 180,
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: _IssuesBox(
                    issues: r.issues,
                    expanded: _showIssues || r.isEmpty,
                    onToggle: () => setState(() => _showIssues = !_showIssues),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ZoomControls extends StatelessWidget {
  const _ZoomControls({
    required this.scale,
    required this.enabled,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFit,
  });

  final double scale;
  final bool enabled;
  final VoidCallback onZoomIn, onZoomOut, onFit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget btn(IconData icon, String tip, VoidCallback onTap) => IconButton(
      tooltip: tip,
      iconSize: 17,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        minimumSize: const Size(30, 30),
        fixedSize: const Size(30, 30),
        padding: EdgeInsets.zero,
      ),
      onPressed: enabled ? onTap : null,
      icon: Icon(icon),
    );
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border.all(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn(Icons.remove, 'Alejar', onZoomOut),
          SizedBox(
            width: 44,
            child: Text(
              '${(scale * 100).round()}%',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          btn(Icons.add, 'Acercar', onZoomIn),
          btn(Icons.fit_screen_outlined, 'Ajustar a la vista', onFit),
        ],
      ),
    );
  }
}

class _IssuesBox extends StatelessWidget {
  const _IssuesBox({required this.issues, required this.expanded, required this.onToggle});
  final List<DiagramIssue> issues;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final err = theme.colorScheme.error;
    return Material(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: err.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 160),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline, size: 15, color: err),
                      const SizedBox(width: 6),
                      Text(
                        issues.length == 1 ? '1 problema en el código' : '${issues.length} problemas en el código',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: err),
                      ),
                    ],
                  ),
                  if (expanded)
                    for (final i in issues)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(i.toString(), style: const TextStyle(fontSize: 12)),
                      ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
