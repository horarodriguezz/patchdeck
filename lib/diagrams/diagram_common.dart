import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

/// Measures a (possibly multi-line) label. Layouts are pure Dart and get the
/// measuring from the widget, which uses the real fonts.
typedef MeasureText = Size Function(String text, {bool bold, double fontSize});

/// A problem in the source, by 1-based line number.
class DiagramIssue {
  const DiagramIssue(this.line, this.message);
  final int line;
  final String message;

  @override
  String toString() => 'Línea $line: $message';
}

/// Optional colors from `style` / `classDef` (ARGB ints).
class DiagramStyle {
  const DiagramStyle({this.fill, this.stroke, this.color, this.dashed = false});
  final int? fill;
  final int? stroke;
  final int? color;
  final bool dashed;

  bool get isEmpty => fill == null && stroke == null && color == null && !dashed;

  DiagramStyle merge(DiagramStyle? o) => o == null
      ? this
      : DiagramStyle(
          fill: o.fill ?? fill,
          stroke: o.stroke ?? stroke,
          color: o.color ?? color,
          dashed: o.dashed || dashed,
        );

  /// `fill:#f9f,stroke:#333,stroke-width:2px,color:#fff,stroke-dasharray: 5 5`.
  static DiagramStyle parse(String props) {
    int? fill, stroke, color;
    var dashed = false;
    for (final part in props.split(',')) {
      final i = part.indexOf(':');
      if (i < 0) continue;
      final k = part.substring(0, i).trim().toLowerCase();
      final v = part.substring(i + 1).trim().replaceAll(';', '');
      switch (k) {
        case 'fill' || 'background' || 'background-color':
          fill = parseCssColor(v) ?? fill;
        case 'stroke' || 'border-color':
          stroke = parseCssColor(v) ?? stroke;
        case 'color':
          color = parseCssColor(v) ?? color;
        case 'stroke-dasharray':
          dashed = true;
      }
    }
    return DiagramStyle(fill: fill, stroke: stroke, color: color, dashed: dashed);
  }
}

const Map<String, int> _named = {
  'white': 0xFFFFFFFF,
  'black': 0xFF000000,
  'red': 0xFFE5534B,
  'green': 0xFF57AB5A,
  'blue': 0xFF539BF5,
  'yellow': 0xFFC69026,
  'orange': 0xFFE0823D,
  'purple': 0xFFB083F0,
  'pink': 0xFFE275AD,
  'gray': 0xFF8B949E,
  'grey': 0xFF8B949E,
  'transparent': 0x00000000,
};

/// `#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb(…)`, `rgba(…)` or a few names.
int? parseCssColor(String v) {
  final s = v.trim().toLowerCase();
  if (_named.containsKey(s)) return _named[s];
  if (s.startsWith('#')) {
    var h = s.substring(1);
    if (h.length == 3 || h.length == 4) h = h.split('').map((c) => '$c$c').join();
    if (!RegExp(r'^[0-9a-f]+$').hasMatch(h)) return null;
    if (h.length == 6) return 0xFF000000 | int.parse(h, radix: 16);
    if (h.length == 8) {
      final rgb = int.parse(h.substring(0, 6), radix: 16);
      final a = int.parse(h.substring(6), radix: 16);
      return (a << 24) | rgb;
    }
    return null;
  }
  final m = RegExp(r'^rgba?\(([^)]*)\)$').firstMatch(s);
  if (m != null) {
    final p = m.group(1)!.split(RegExp(r'[,\s/]+')).where((e) => e.isNotEmpty).toList();
    if (p.length < 3) return null;
    int ch(String x) => (double.tryParse(x.replaceAll('%', '')) ?? 0).round().clamp(0, 255);
    final a = p.length > 3 ? ((double.tryParse(p[3]) ?? 1) * 255).round().clamp(0, 255) : 255;
    return (a << 24) | (ch(p[0]) << 16) | (ch(p[1]) << 8) | ch(p[2]);
  }
  return null;
}

/// Mermaid label text: quotes stripped, `<br>` as line breaks, a few
/// entities and markdown-string backticks.
String cleanLabel(String s) {
  var t = s.trim();
  if (t.length >= 2 && t.startsWith('"') && t.endsWith('"')) t = t.substring(1, t.length - 1);
  if (t.length >= 2 && t.startsWith('`') && t.endsWith('`')) t = t.substring(1, t.length - 1);
  t = t.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  t = t.replaceAll('\\n', '\n');
  t = t
      .replaceAll('#quot;', '"')
      .replaceAll('#59;', ';')
      .replaceAll('#35;', '#')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
  return t.split('\n').map((l) => l.trim()).join('\n');
}

/// Strips a trailing `%% comment` (outside quotes).
String stripComment(String line) {
  var inQuote = false;
  for (var i = 0; i < line.length - 1; i++) {
    final c = line[i];
    if (c == '"') inQuote = !inQuote;
    if (!inQuote && c == '%' && line[i + 1] == '%') return line.substring(0, i);
  }
  return line;
}

/// Lines of the source with front matter (`---` … `---`) removed, as
/// (1-based line number, text without comment, trimmed).
List<(int, String)> sourceLines(String source) {
  final out = <(int, String)>[];
  final lines = source.replaceAll('\r\n', '\n').split('\n');
  var i = 0;
  // Front matter only at the very top.
  while (i < lines.length && lines[i].trim().isEmpty) {
    i++;
  }
  if (i < lines.length && lines[i].trim() == '---') {
    final close = lines.indexWhere((l) => l.trim() == '---', i + 1);
    if (close > 0) i = close + 1;
  }
  for (; i < lines.length; i++) {
    final t = stripComment(lines[i]).trim();
    if (t.isNotEmpty) out.add((i + 1, t));
  }
  return out;
}

/// Where an edge between [from] (inside [rect]) and [toward] leaves the
/// rectangle's border.
Offset clipToRect(Rect rect, Offset toward) {
  final c = rect.center;
  final d = toward - c;
  if (d.dx == 0 && d.dy == 0) return c;
  final hw = rect.width / 2, hh = rect.height / 2;
  final tx = d.dx == 0 ? double.infinity : hw / d.dx.abs();
  final ty = d.dy == 0 ? double.infinity : hh / d.dy.abs();
  final t = tx < ty ? tx : ty;
  return t >= 1 ? toward : c + d * t;
}

/// Same for a rhombus inscribed in [rect].
Offset clipToDiamond(Rect rect, Offset toward) {
  final c = rect.center;
  final d = toward - c;
  if (d.dx == 0 && d.dy == 0) return c;
  final hw = rect.width / 2, hh = rect.height / 2;
  final t = 1 / (d.dx.abs() / hw + d.dy.abs() / hh);
  return t >= 1 ? toward : c + d * t;
}

/// Same for an ellipse inscribed in [rect].
Offset clipToEllipse(Rect rect, Offset toward) {
  final c = rect.center;
  final d = toward - c;
  if (d.dx == 0 && d.dy == 0) return c;
  final a = rect.width / 2, b = rect.height / 2;
  final k = (d.dx * d.dx) / (a * a) + (d.dy * d.dy) / (b * b);
  final t = 1 / math.sqrt(k);
  return t >= 1 ? toward : c + d * t;
}
