import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../diagrams/diagram_common.dart';
import '../../diagrams/flowchart.dart';
import '../../diagrams/sequence.dart';
import '../../theme/app_themes.dart';

/// Colors of the diagrams, from the app theme.
class DiagramPalette {
  DiagramPalette.of(ThemeData theme)
    : background = theme.colorScheme.surface,
      nodeFill = theme.colorScheme.surfaceContainerHigh,
      nodeStroke = Color.lerp(theme.dividerColor, theme.colorScheme.onSurface, 0.35)!,
      text = theme.colorScheme.onSurface,
      muted = theme.colorScheme.onSurfaceVariant,
      edge = Color.lerp(theme.colorScheme.onSurfaceVariant, theme.colorScheme.onSurface, 0.2)!,
      accent = theme.colorScheme.primary,
      clusterFill = theme.colorScheme.primary.withValues(alpha: theme.brightness == Brightness.dark ? 0.06 : 0.04),
      clusterStroke = theme.dividerColor,
      noteFill = theme.brightness == Brightness.dark ? const Color(0x33C69026) : const Color(0xFFFFF5D1),
      noteStroke = theme.brightness == Brightness.dark ? const Color(0x99C69026) : const Color(0xFFD9B84A),
      activation = Color.lerp(theme.colorScheme.surfaceContainerHigh, theme.colorScheme.primary, 0.25)!,
      fonts = DiagramFonts(
        theme.textTheme.bodyMedium?.fontFamily ?? uiFamily,
        theme.textTheme.bodyMedium?.fontFamilyFallback ?? uiFallback,
      );

  final Color background, nodeFill, nodeStroke, text, muted, edge, accent;
  final Color clusterFill, clusterStroke, noteFill, noteStroke, activation;
  final DiagramFonts fonts;

  List<Object> get _props => [
    background, nodeFill, nodeStroke, text, muted, edge, accent, //
    clusterFill, clusterStroke, noteFill, noteStroke, activation, fonts,
  ];

  // By value: a rebuild with the same theme must not repaint the diagram.
  @override
  bool operator ==(Object other) {
    if (other is! DiagramPalette) return false;
    final a = _props, b = other._props;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_props);

  TextStyle style(double size, {Color? color, bool bold = false}) => fonts.style(size, color: color, bold: bold);
}

/// The UI font of the app (the same the rest of the interface uses).
class DiagramFonts {
  const DiagramFonts(this.family, this.fallback);
  final String? family;
  final List<String> fallback;

  TextStyle style(double size, {Color? color, bool bold = false}) => TextStyle(
    fontFamily: family,
    fontFamilyFallback: fallback,
    fontSize: size,
    height: 1.25,
    color: color,
    fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
  );

  @override
  bool operator ==(Object other) =>
      other is DiagramFonts && other.family == family && other.fallback.join(',') == fallback.join(',');

  @override
  int get hashCode => Object.hash(family, fallback.join(','));
}

/// The [MeasureText] the layouts use: real fonts, cached.
class TextMeasurer {
  TextMeasurer(this.fonts);
  final DiagramFonts fonts;
  final Map<String, Size> _cache = {};

  Size call(String text, {bool bold = false, double fontSize = 13}) {
    final key = '$fontSize|$bold|$text';
    return _cache.putIfAbsent(key, () {
      final tp = TextPainter(
        text: TextSpan(
          text: text.isEmpty ? ' ' : text,
          style: fonts.style(fontSize, bold: bold),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout();
      final s = Size(tp.width.ceilToDouble(), tp.height.ceilToDouble());
      tp.dispose();
      return s;
    });
  }
}

void _text(Canvas canvas, String text, Offset center, TextStyle style, {TextAlign align = TextAlign.center}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textAlign: align,
  )..layout();
  tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  tp.dispose();
}

void _textAt(Canvas canvas, String text, Offset topLeft, TextStyle style) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, topLeft);
  tp.dispose();
}

/// Strokes [path] dashed.
void _dashed(Canvas canvas, Path path, Paint paint, {double dash = 5, double gap = 4}) {
  for (final m in path.computeMetrics()) {
    var d = 0.0;
    while (d < m.length) {
      canvas.drawPath(m.extractPath(d, math.min(d + dash, m.length)), paint);
      d += dash + gap;
    }
  }
}

Color? _c(int? argb) => argb == null ? null : Color(argb);

// ================================================================ flowchart

class FlowchartPainter extends CustomPainter {
  FlowchartPainter(this.layout, this.palette);
  final FlowLayout layout;
  final DiagramPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final p = palette;
    // Subgraphs, outermost first.
    for (final c in layout.clusters) {
      final r = RRect.fromRectAndRadius(c.rect, const Radius.circular(8));
      canvas.drawRRect(r, Paint()..color = _c(c.cluster.style.fill) ?? p.clusterFill);
      canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = _c(c.cluster.style.stroke) ?? p.clusterStroke,
      );
      if (c.cluster.title.isNotEmpty) {
        _textAt(
          canvas,
          c.cluster.title,
          c.rect.topLeft + const Offset(10, 5),
          palette.style(fontSizeFlow - 1.5, color: _c(c.cluster.style.color) ?? p.muted, bold: true),
        );
      }
    }
    for (final e in layout.edges) {
      _edge(canvas, e);
    }
    for (final n in layout.nodes) {
      _node(canvas, n);
    }
    // Labels last: on top of edges that cross them.
    for (final e in layout.edges) {
      final lr = e.labelRect;
      final label = e.edge.label;
      if (label == null) continue;
      final rect = lr ?? Rect.fromCenter(center: _midpoint(e.points), width: 10, height: 10);
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: palette.style(fontSizeFlow - 1, color: p.muted),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout();
      final box = Rect.fromCenter(center: rect.center, width: tp.width + 10, height: tp.height + 4);
      canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(4)), Paint()..color = p.background);
      tp.paint(canvas, box.center - Offset(tp.width / 2, tp.height / 2));
      tp.dispose();
    }
  }

  Offset _midpoint(List<Offset> pts) {
    if (pts.length.isOdd) return pts[pts.length ~/ 2];
    return (pts[pts.length ~/ 2 - 1] + pts[pts.length ~/ 2]) / 2;
  }

  void _edge(Canvas canvas, FlowLayoutEdge e) {
    if (e.edge.line == LineStyle.invisible || e.points.length < 2) return;
    final color = _c(e.edge.style.stroke) ?? palette.edge;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = e.edge.line == LineStyle.thick ? 2.6 : 1.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final pts = List.of(e.points);
    // Leave room for the arrowheads.
    const inset = 6.0;
    if (e.edge.head != ArrowHead.none) pts[pts.length - 1] = _back(pts[pts.length - 1], pts[pts.length - 2], inset);
    if (e.edge.tail != ArrowHead.none) pts[0] = _back(pts[0], pts[1], inset);
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    if (pts.length == 2) {
      path.lineTo(pts.last.dx, pts.last.dy);
    } else if (pts.length == 4 && e.labelRect == null && e.edge.from == e.edge.to) {
      path.cubicTo(pts[1].dx, pts[1].dy, pts[2].dx, pts[2].dy, pts[3].dx, pts[3].dy);
    } else {
      for (var i = 1; i < pts.length - 1; i++) {
        final m = (pts[i] + pts[i + 1]) / 2;
        path.quadraticBezierTo(
          pts[i].dx,
          pts[i].dy,
          i == pts.length - 2 ? pts.last.dx : m.dx,
          i == pts.length - 2 ? pts.last.dy : m.dy,
        );
      }
    }
    if (e.edge.line == LineStyle.dotted || e.edge.style.dashed) {
      _dashed(canvas, path, paint, dash: 4, gap: 4);
    } else {
      canvas.drawPath(path, paint);
    }
    _head(canvas, e.edge.head, e.points[e.points.length - 1], e.points[e.points.length - 2], color);
    _head(canvas, e.edge.tail, e.points[0], e.points[1], color);
  }

  Offset _back(Offset tip, Offset from, double by) {
    final d = tip - from;
    final len = d.distance;
    if (len < by * 1.5) return tip;
    return tip - d / len * by;
  }

  void _head(Canvas canvas, ArrowHead h, Offset tip, Offset from, Color color) {
    if (h == ArrowHead.none) return;
    final d = tip - from;
    final len = d.distance;
    if (len == 0) return;
    final u = d / len;
    final n = Offset(-u.dy, u.dx);
    final fill = Paint()..color = color;
    switch (h) {
      case ArrowHead.arrow:
        const l = 9.0, w = 4.5;
        final base = tip - u * l;
        canvas.drawPath(
          Path()
            ..moveTo(tip.dx, tip.dy)
            ..lineTo((base + n * w).dx, (base + n * w).dy)
            ..lineTo((base - n * w).dx, (base - n * w).dy)
            ..close(),
          fill,
        );
      case ArrowHead.circle:
        canvas.drawCircle(tip - u * 4, 4, fill);
      case ArrowHead.cross:
        final c = tip - u * 5;
        final s = Paint()
          ..color = color
          ..strokeWidth = 1.8;
        canvas.drawLine(c + (u + n) * 4, c - (u + n) * 4, s);
        canvas.drawLine(c + (u - n) * 4, c - (u - n) * 4, s);
      case ArrowHead.none:
        break;
    }
  }

  void _node(Canvas canvas, FlowLayoutNode n) {
    final p = palette;
    final st = n.node.style;
    final fill = Paint()..color = _c(st.fill) ?? p.nodeFill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = _c(st.stroke) ?? p.nodeStroke;
    final r = n.rect;
    final path = nodePath(n.node.shape, r);
    canvas.drawPath(path, fill);
    if (st.dashed) {
      _dashed(canvas, path, stroke);
    } else {
      canvas.drawPath(path, stroke);
    }
    switch (n.node.shape) {
      case NodeShape.subroutine:
        canvas.drawLine(Offset(r.left + 7, r.top), Offset(r.left + 7, r.bottom), stroke);
        canvas.drawLine(Offset(r.right - 7, r.top), Offset(r.right - 7, r.bottom), stroke);
      case NodeShape.cylinder:
        const e = 7.0;
        canvas.drawArc(Rect.fromLTWH(r.left, r.top, r.width, e * 2), 0, math.pi, false, stroke);
      case NodeShape.doubleCircle:
        canvas.drawOval(r.deflate(4), stroke);
      default:
        break;
    }
    var center = r.center;
    if (n.node.shape == NodeShape.cylinder) center += const Offset(0, 4);
    if (n.node.shape == NodeShape.asymmetric) center += Offset(r.height * 0.12, 0);
    _text(canvas, n.node.text, center, palette.style(fontSizeFlow, color: _c(st.color) ?? p.text));
  }

  @override
  bool shouldRepaint(FlowchartPainter old) => old.layout != layout || old.palette != palette;
}

/// Outline of a node shape inside [r].
Path nodePath(NodeShape shape, Rect r) {
  final path = Path();
  switch (shape) {
    case NodeShape.rect:
    case NodeShape.subroutine:
      path.addRRect(RRect.fromRectAndRadius(r, const Radius.circular(4)));
    case NodeShape.round:
      path.addRRect(RRect.fromRectAndRadius(r, const Radius.circular(12)));
    case NodeShape.stadium:
      path.addRRect(RRect.fromRectAndRadius(r, Radius.circular(r.height / 2)));
    case NodeShape.circle:
    case NodeShape.doubleCircle:
      path.addOval(r);
    case NodeShape.diamond:
      path
        ..moveTo(r.center.dx, r.top)
        ..lineTo(r.right, r.center.dy)
        ..lineTo(r.center.dx, r.bottom)
        ..lineTo(r.left, r.center.dy)
        ..close();
    case NodeShape.hexagon:
      final k = r.height / 2 * 0.5;
      path
        ..moveTo(r.left + k, r.top)
        ..lineTo(r.right - k, r.top)
        ..lineTo(r.right, r.center.dy)
        ..lineTo(r.right - k, r.bottom)
        ..lineTo(r.left + k, r.bottom)
        ..lineTo(r.left, r.center.dy)
        ..close();
    case NodeShape.parallelogram:
    case NodeShape.parallelogramAlt:
      final k = r.height * 0.3 * (shape == NodeShape.parallelogram ? 1 : -1);
      path
        ..moveTo(r.left + k.clamp(0, 999), r.top)
        ..lineTo(r.right + k.clamp(-999, 0), r.top)
        ..lineTo(r.right - k.clamp(0, 999), r.bottom)
        ..lineTo(r.left - k.clamp(-999, 0), r.bottom)
        ..close();
    case NodeShape.trapezoid:
    case NodeShape.trapezoidAlt:
      final k = r.height * 0.3;
      final top = shape == NodeShape.trapezoid ? k : 0.0, bottom = shape == NodeShape.trapezoid ? 0.0 : k;
      path
        ..moveTo(r.left + top, r.top)
        ..lineTo(r.right - top, r.top)
        ..lineTo(r.right - bottom, r.bottom)
        ..lineTo(r.left + bottom, r.bottom)
        ..close();
    case NodeShape.cylinder:
      const e = 7.0;
      path
        ..moveTo(r.left, r.top + e)
        ..arcTo(Rect.fromLTWH(r.left, r.top, r.width, e * 2), math.pi, math.pi, false)
        ..lineTo(r.right, r.bottom - e)
        ..arcTo(Rect.fromLTWH(r.left, r.bottom - e * 2, r.width, e * 2), 0, math.pi, false)
        ..close();
    case NodeShape.asymmetric:
      final k = r.height * 0.35;
      path
        ..moveTo(r.left, r.top)
        ..lineTo(r.right, r.top)
        ..lineTo(r.right, r.bottom)
        ..lineTo(r.left, r.bottom)
        ..lineTo(r.left + k, r.center.dy)
        ..close();
  }
  return path;
}

// ================================================================= sequence

class SequencePainter extends CustomPainter {
  SequencePainter(this.layout, this.palette);
  final SequenceLayout layout;
  final DiagramPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final p = palette;
    final l = layout;

    // Block frames, outermost first, behind everything.
    final blocks = [...l.blocks]..sort((a, b) => a.depth.compareTo(b.depth));
    for (final b in blocks) {
      if (b.start.kind == 'rect') {
        canvas.drawRect(b.rect, Paint()..color = _c(b.start.color) ?? p.clusterFill);
      }
    }

    // Lifelines.
    final life = Paint()
      ..color = p.nodeStroke
      ..strokeWidth = 1;
    for (final pt in l.participants) {
      _dashed(
        canvas,
        Path()
          ..moveTo(pt.x, pt.top.bottom)
          ..lineTo(pt.x, pt.bottom.top),
        life,
        dash: 4,
        gap: 4,
      );
    }
    for (final a in l.activations) {
      canvas.drawRect(a.rect, Paint()..color = p.activation);
      canvas.drawRect(
        a.rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = p.nodeStroke,
      );
    }
    for (final b in blocks) {
      if (b.start.kind != 'rect') _block(canvas, b);
    }
    for (final pt in l.participants) {
      _participant(canvas, pt.participant, pt.top);
      _participant(canvas, pt.participant, pt.bottom);
    }
    for (final m in l.messages) {
      _message(canvas, m);
    }
    for (final n in l.notes) {
      final r = n.rect;
      canvas.drawRect(r, Paint()..color = p.noteFill);
      canvas.drawRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = p.noteStroke,
      );
      _text(canvas, n.note.text, r.center, palette.style(fontSizeSeq - 0.5, color: p.text));
    }
  }

  void _participant(Canvas canvas, SeqParticipant pt, Rect r) {
    final p = palette;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = p.nodeStroke;
    final style = palette.style(fontSizeSeq, color: p.text, bold: true);
    if (pt.actor) {
      // Stick figure over the name.
      final cx = r.center.dx;
      final top = r.top + 2;
      final s = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = p.text;
      canvas.drawCircle(Offset(cx, top + 4), 4, s);
      canvas.drawLine(Offset(cx, top + 8), Offset(cx, top + 17), s);
      canvas.drawLine(Offset(cx - 7, top + 11), Offset(cx + 7, top + 11), s);
      canvas.drawLine(Offset(cx, top + 17), Offset(cx - 5, top + 23), s);
      canvas.drawLine(Offset(cx, top + 17), Offset(cx + 5, top + 23), s);
      _text(canvas, pt.label, Offset(cx, (top + 26 + r.bottom) / 2), style);
      return;
    }
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(5));
    canvas.drawRRect(rr, Paint()..color = p.nodeFill);
    canvas.drawRRect(rr, stroke);
    _text(canvas, pt.label, r.center, style);
  }

  void _block(Canvas canvas, SeqLayoutBlock b) {
    final p = palette;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = p.nodeStroke;
    final r = b.rect;
    canvas.drawRect(r, stroke);
    // Kind tab: a pentagon in the top-left corner.
    final kindStyle = palette.style(fontSizeSeq - 1, color: p.text, bold: true);
    final tp = TextPainter(
      text: TextSpan(text: b.start.kind, style: kindStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    final tw = tp.width + 14, th = tp.height + 4;
    final tab = Path()
      ..moveTo(r.left, r.top)
      ..lineTo(r.left + tw + 6, r.top)
      ..lineTo(r.left + tw + 6, r.top + th - 5)
      ..lineTo(r.left + tw, r.top + th)
      ..lineTo(r.left, r.top + th)
      ..close();
    canvas.drawPath(tab, Paint()..color = p.nodeFill);
    canvas.drawPath(tab, stroke);
    tp.paint(canvas, Offset(r.left + 7, r.top + 2));
    tp.dispose();
    final labelStyle = palette.style(fontSizeSeq - 1, color: p.muted);
    if (b.start.label.isNotEmpty) {
      _textAt(canvas, '[${b.start.label}]', Offset(r.left + tw + 14, r.top + 2), labelStyle);
    }
    for (final (y, label) in b.sections) {
      _dashed(
        canvas,
        Path()
          ..moveTo(r.left, y)
          ..lineTo(r.right, y),
        stroke,
        dash: 5,
        gap: 3,
      );
      if (label.isNotEmpty) {
        final t = TextPainter(
          text: TextSpan(text: '[$label]', style: labelStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        t.paint(canvas, Offset(r.center.dx - t.width / 2, y + 3));
        t.dispose();
      }
    }
  }

  void _message(Canvas canvas, SeqLayoutMessage m) {
    final p = palette;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..color = p.edge;
    final msg = m.message;
    final path = Path()..moveTo(m.start.dx, m.start.dy);
    Offset tip, from;
    if (m.selfLoop) {
      const w = 34.0;
      path
        ..lineTo(m.start.dx + w, m.start.dy)
        ..lineTo(m.start.dx + w, m.end.dy)
        ..lineTo(m.end.dx + 2, m.end.dy);
      tip = m.end;
      from = Offset(m.end.dx + w, m.end.dy);
    } else {
      path.lineTo(m.end.dx, m.end.dy);
      tip = m.end;
      from = m.start;
    }
    if (msg.style == SeqLine.dotted) {
      _dashed(canvas, path, paint, dash: 5, gap: 4);
    } else {
      canvas.drawPath(path, paint);
    }
    _head(canvas, msg.head, tip, from);
    if (msg.both && !m.selfLoop) _head(canvas, msg.head, m.start, m.end);

    _text(canvas, msg.text, m.labelRect.center, palette.style(fontSizeSeq - 0.5, color: p.text));
    if (m.number != null) {
      final c = m.start;
      canvas.drawCircle(c, 9, Paint()..color = p.accent);
      _text(canvas, '${m.number}', c, palette.style(10, color: p.background, bold: true));
    }
  }

  void _head(Canvas canvas, SeqHead h, Offset tip, Offset from) {
    final d = tip - from;
    final len = d.distance;
    if (len == 0 || h == SeqHead.none) return;
    final u = d / len;
    final n = Offset(-u.dy, u.dx);
    final color = palette.edge;
    switch (h) {
      case SeqHead.arrow:
        const l = 9.0, w = 4.5;
        final base = tip - u * l;
        canvas.drawPath(
          Path()
            ..moveTo(tip.dx, tip.dy)
            ..lineTo((base + n * w).dx, (base + n * w).dy)
            ..lineTo((base - n * w).dx, (base - n * w).dy)
            ..close(),
          Paint()..color = color,
        );
      case SeqHead.open:
        final s = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = color;
        final base = tip - u * 9;
        canvas.drawLine(tip, base + n * 5, s);
        canvas.drawLine(tip, base - n * 5, s);
      case SeqHead.cross:
        final c = tip - u * 5;
        final s = Paint()
          ..color = color
          ..strokeWidth = 1.8;
        canvas.drawLine(c + (u + n) * 4, c - (u + n) * 4, s);
        canvas.drawLine(c + (u - n) * 4, c - (u - n) * 4, s);
      case SeqHead.none:
        break;
    }
  }

  @override
  bool shouldRepaint(SequencePainter old) => old.layout != layout || old.palette != palette;
}

/// Renders a diagram into a PNG (for "Copiar como imagen" / tests).
Future<ui.Image> renderDiagramImage(CustomPainter painter, Size size, Color background, {double scale = 2}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(scale);
  canvas.drawRect(Offset.zero & size, Paint()..color = background);
  painter.paint(canvas, size);
  final picture = recorder.endRecording();
  final img = await picture.toImage((size.width * scale).ceil(), (size.height * scale).ceil());
  picture.dispose();
  return img;
}
