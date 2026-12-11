import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'diagram_common.dart';

// =================================================================== model

enum FlowDirection { tb, bt, lr, rl }

enum NodeShape {
  rect,
  round,
  stadium,
  subroutine,
  cylinder,
  circle,
  doubleCircle,
  diamond,
  hexagon,
  parallelogram,
  parallelogramAlt,
  trapezoid,
  trapezoidAlt,
  asymmetric,
}

enum LineStyle { solid, dotted, thick, invisible }

enum ArrowHead { none, arrow, circle, cross }

class FlowNode {
  FlowNode(this.id, {this.label, this.shape = NodeShape.rect});
  final String id;
  String? label;
  NodeShape shape;
  final List<String> classes = [];
  DiagramStyle style = const DiagramStyle();

  /// Innermost subgraph it was declared in.
  String? cluster;
  String get text => label ?? id;
}

class FlowEdge {
  FlowEdge({
    required this.from,
    required this.to,
    this.label,
    this.line = LineStyle.solid,
    this.head = ArrowHead.arrow,
    this.tail = ArrowHead.none,
    this.length = 1,
  });
  String from;
  String to;
  final String? label;
  final LineStyle line;
  final ArrowHead head;
  final ArrowHead tail;

  /// Extra dashes (`--->`) ask for longer edges: more ranks between ends.
  final int length;
  DiagramStyle style = const DiagramStyle();
}

class FlowCluster {
  FlowCluster(this.id, this.title, this.parent);
  final String id;
  final String title;
  final String? parent;
  final List<String> nodes = [];
  DiagramStyle style = const DiagramStyle();
}

class Flowchart {
  FlowDirection direction = FlowDirection.tb;
  final Map<String, FlowNode> nodes = {};
  final List<FlowEdge> edges = [];
  final Map<String, FlowCluster> clusters = {};
  final List<DiagramIssue> issues = [];
}

// ================================================================== parser

const _idChar = r'[\p{L}\p{N}_$]';
final _idStart = RegExp('^$_idChar', unicode: true);
final _isIdChar = RegExp('^$_idChar', unicode: true);

/// Shape delimiters, longest first.
const List<(String, String, NodeShape)> _shapes = [
  ('(((', ')))', NodeShape.doubleCircle),
  ('((', '))', NodeShape.circle),
  ('([', '])', NodeShape.stadium),
  ('[[', ']]', NodeShape.subroutine),
  ('[(', ')]', NodeShape.cylinder),
  ('{{', '}}', NodeShape.hexagon),
  ('[/', '/]', NodeShape.parallelogram),
  ('[\\', '\\]', NodeShape.parallelogramAlt),
  ('[', ']', NodeShape.rect),
  ('(', ')', NodeShape.round),
  ('{', '}', NodeShape.diamond),
  ('>', ']', NodeShape.asymmetric),
];

final _linkRe = RegExp(
  r'^(<|x(?=[-=.])|o(?=[-=.]))?(-{2,}|={2,}|-\.+-|~{3,})(>|x(?![\p{L}\p{N}_])|o(?![\p{L}\p{N}_]))?',
  unicode: true,
);
final _textLinkCloseRe = RegExp(r'(-{2,}|={2,}|\.+-)(>|x|o)?');

/// Parses the `flowchart` / `graph` subset of Mermaid. Unknown statements are
/// reported in [Flowchart.issues] and skipped; whatever parsed is kept.
Flowchart parseFlowchart(String source) {
  final fc = Flowchart();
  final classDefs = <String, DiagramStyle>{};
  final nodeStyles = <String, DiagramStyle>{};
  final linkStyles = <String, DiagramStyle>{};
  final stack = <String>[];
  var clusterSeq = 0;
  var headerSeen = false;

  FlowNode touch(String id, String? cluster) {
    final n = fc.nodes.putIfAbsent(id, () => FlowNode(id));
    // Mentioned inside a subgraph: it belongs there (the first one that
    // mentions it, like Mermaid), even if it was declared before.
    if (n.cluster == null && cluster != null) {
      n.cluster = cluster;
      fc.clusters[cluster]!.nodes.add(id);
    }
    return n;
  }

  for (final (lineNo, line) in sourceLines(source)) {
    for (final stmt in _splitStatements(line)) {
      final s = stmt.trim();
      if (s.isEmpty) continue;
      final word = s.split(RegExp(r'\s+')).first;
      if (!headerSeen) {
        if (word == 'flowchart' || word == 'graph') {
          headerSeen = true;
          final dir = s.split(RegExp(r'\s+')).skip(1).firstOrNull?.toUpperCase();
          fc.direction = switch (dir) {
            'LR' => FlowDirection.lr,
            'RL' => FlowDirection.rl,
            'BT' => FlowDirection.bt,
            _ => FlowDirection.tb,
          };
          continue;
        }
        fc.issues.add(DiagramIssue(lineNo, 'Se esperaba "flowchart TD" (o graph LR, …) al comienzo'));
        headerSeen = true;
      }
      final current = stack.isEmpty ? null : stack.last;
      switch (word) {
        case 'subgraph':
          final rest = s.substring(8).trim();
          String id, title;
          final m = RegExp(r'^([^\s\[]+)\s*\[(.*)\]$').firstMatch(rest);
          if (m != null) {
            id = m.group(1)!;
            title = cleanLabel(m.group(2)!);
          } else if (rest.isEmpty) {
            id = 'subgraph${clusterSeq++}';
            title = '';
          } else if (rest.startsWith('"')) {
            title = cleanLabel(rest);
            id = 'subgraph${clusterSeq++}';
          } else if (!rest.contains(RegExp(r'\s'))) {
            id = rest;
            title = rest;
          } else {
            title = cleanLabel(rest);
            id = title;
          }
          var uid = id;
          for (var k = 2; fc.clusters.containsKey(uid); k++) {
            uid = '$id$k';
          }
          fc.clusters[uid] = FlowCluster(uid, title, current);
          stack.add(uid);
          continue;
        case 'end':
          if (stack.isEmpty) {
            fc.issues.add(DiagramIssue(lineNo, '"end" sin subgraph'));
          } else {
            stack.removeLast();
          }
          continue;
        case 'direction':
          continue; // per-subgraph direction: not supported, ignored
        case 'classDef':
          final m = RegExp(r'^classDef\s+(\S+)\s+(.*)$').firstMatch(s);
          if (m != null) {
            final st = DiagramStyle.parse(m.group(2)!);
            for (final name in m.group(1)!.split(',')) {
              classDefs[name.trim()] = st;
            }
          }
          continue;
        case 'class':
          final m = RegExp(r'^class\s+(\S+)\s+(\S+)').firstMatch(s);
          if (m != null) {
            for (final id in m.group(1)!.split(',')) {
              touch(id.trim(), current).classes.add(m.group(2)!);
            }
          }
          continue;
        case 'style':
          final m = RegExp(r'^style\s+(\S+)\s+(.*)$').firstMatch(s);
          if (m != null) nodeStyles[m.group(1)!] = DiagramStyle.parse(m.group(2)!);
          continue;
        case 'linkStyle':
          final m = RegExp(r'^linkStyle\s+(\S+)\s+(.*)$').firstMatch(s);
          if (m != null) {
            final st = DiagramStyle.parse(m.group(2)!);
            for (final i in m.group(1)!.split(',')) {
              linkStyles[i.trim()] = st;
            }
          }
          continue;
        case 'click' || 'accTitle' || 'accDescr' || 'accTitle:' || 'accDescr:':
          continue;
      }
      final err = _parseChain(s, fc, current, touch);
      if (err != null) fc.issues.add(DiagramIssue(lineNo, err));
    }
  }
  if (!headerSeen) fc.issues.add(const DiagramIssue(1, 'El diagrama está vacío'));
  if (stack.isNotEmpty) {
    fc.issues.add(DiagramIssue(sourceLines(source).lastOrNull?.$1 ?? 1, 'Falta "end" de un subgraph'));
  }

  // Styles.
  for (final n in fc.nodes.values) {
    var st = classDefs['default'] ?? const DiagramStyle();
    for (final c in n.classes) {
      st = st.merge(classDefs[c]);
    }
    n.style = st.merge(nodeStyles[n.id]);
  }
  for (final c in fc.clusters.values) {
    c.style = nodeStyles[c.id] ?? const DiagramStyle();
  }
  for (var i = 0; i < fc.edges.length; i++) {
    fc.edges[i].style = (linkStyles['default'] ?? const DiagramStyle()).merge(linkStyles['$i']);
  }

  // Edges to a subgraph point at it: attach them to its first node.
  for (final c in fc.clusters.values) {
    final n = fc.nodes[c.id];
    if (n == null || n.label != null) continue;
    final target = _firstNode(fc, c.id);
    if (target == null) continue;
    fc.nodes.remove(c.id);
    for (final cl in fc.clusters.values) {
      cl.nodes.remove(c.id);
    }
    for (final e in fc.edges) {
      if (e.from == c.id) e.from = target;
      if (e.to == c.id) e.to = target;
    }
  }
  return fc;
}

String? _firstNode(Flowchart fc, String cluster) {
  final c = fc.clusters[cluster]!;
  for (final n in c.nodes) {
    if (n != cluster) return n;
  }
  for (final child in fc.clusters.values) {
    if (child.parent == cluster) {
      final n = _firstNode(fc, child.id);
      if (n != null) return n;
    }
  }
  return null;
}

/// Splits on `;` outside quotes and brackets.
List<String> _splitStatements(String line) {
  final out = <String>[];
  var depth = 0;
  var quote = false;
  var start = 0;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (c == '"') quote = !quote;
    if (quote) continue;
    if ('[({'.contains(c)) depth++;
    if (')]}'.contains(c) && depth > 0) depth--;
    if (c == ';' && depth == 0) {
      out.add(line.substring(start, i));
      start = i + 1;
    }
  }
  out.add(line.substring(start));
  return out;
}

class _Cursor {
  _Cursor(this.s);
  final String s;
  int i = 0;
  bool get done => i >= s.length;
  String get rest => s.substring(i);
  void skipWs() {
    while (i < s.length && (s[i] == ' ' || s[i] == '\t')) {
      i++;
    }
  }
}

/// `A[x] --> B & C -->|y| D`. Returns an error message, or null.
String? _parseChain(String s, Flowchart fc, String? cluster, FlowNode Function(String, String?) touch) {
  final c = _Cursor(s);
  List<String>? prev;
  _Link? pending;
  while (true) {
    c.skipWs();
    final group = <String>[];
    while (true) {
      c.skipWs();
      final id = _parseNode(c, fc, cluster, touch);
      if (id == null) {
        return c.done ? 'Falta un nodo al final' : 'No entiendo "${_ellipsis(c.rest)}"';
      }
      group.add(id);
      c.skipWs();
      if (!c.done && c.s[c.i] == '&') {
        c.i++;
        continue;
      }
      break;
    }
    if (prev != null) {
      final link = pending!;
      for (final a in prev) {
        for (final b in group) {
          fc.edges.add(
            FlowEdge(
              from: link.reversed ? b : a,
              to: link.reversed ? a : b,
              label: link.label,
              line: link.line,
              head: link.head,
              tail: link.tail,
              length: link.length,
            ),
          );
        }
      }
    }
    c.skipWs();
    if (c.done) return null;
    final link = _parseLink(c);
    if (link == null) return 'No entiendo "${_ellipsis(c.rest)}"';
    pending = link;
    prev = group;
  }
}

String _ellipsis(String s) => s.length > 30 ? '${s.substring(0, 30)}…' : s;

class _Link {
  _Link(this.line, this.head, this.tail, this.length, this.label, {this.reversed = false});
  final LineStyle line;
  final bool reversed;
  final ArrowHead head;
  final ArrowHead tail;
  final int length;
  final String? label;
}

ArrowHead _head(String? c) => switch (c) {
  '>' || '<' => ArrowHead.arrow,
  'x' => ArrowHead.cross,
  'o' => ArrowHead.circle,
  _ => ArrowHead.none,
};

_Link? _parseLink(_Cursor c) {
  final m = _linkRe.firstMatch(c.rest);
  if (m == null) return null;
  final body = m.group(2)!;
  var tail = _head(m.group(1));
  var head = _head(m.group(3));
  var line = body.startsWith('=')
      ? LineStyle.thick
      : body.contains('.')
      ? LineStyle.dotted
      : body.startsWith('~')
      ? LineStyle.invisible
      : LineStyle.solid;
  var length = math.max(1, body.replaceAll('.', '').length - (head == ArrowHead.none ? 2 : 1));
  if (line == LineStyle.dotted) length = math.max(1, body.split('.').length - 1);
  c.i += m.group(0)!.length;
  String? label;

  // `-- text -->`, `== text ==>`, `-. text .->`: an open link followed by text.
  if (head == ArrowHead.none && (body == '--' || body == '==' || body == '-.') && !c.done && c.s[c.i] == ' ') {
    final close = _textLinkCloseRe.allMatches(c.s, c.i).where((x) => x.start > c.i && c.s[x.start - 1] == ' ');
    final cm = close.firstOrNull;
    if (cm != null) {
      label = cleanLabel(c.s.substring(c.i, cm.start));
      head = _head(cm.group(2));
      c.i = cm.end;
      if (body == '-.') line = LineStyle.dotted;
    }
  }
  c.skipWs();
  // `-->|text|`
  if (!c.done && c.s[c.i] == '|') {
    final end = c.s.indexOf('|', c.i + 1);
    if (end < 0) return null;
    label = cleanLabel(c.s.substring(c.i + 1, end));
    c.i = end + 1;
  }
  final text = label?.isEmpty ?? true ? null : label;
  // `A <-- B`: an arrow only at the start, i.e. B → A.
  if (tail != ArrowHead.none && head == ArrowHead.none) return _Link(line, tail, head, length, text, reversed: true);
  return _Link(line, head, tail, length, text);
}

/// A node reference with an optional shape and `:::class`. Returns its id.
String? _parseNode(_Cursor c, Flowchart fc, String? cluster, FlowNode Function(String, String?) touch) {
  if (c.done || !_idStart.hasMatch(c.s[c.i])) return null;
  final start = c.i;
  while (!c.done) {
    final ch = c.s[c.i];
    if (_isIdChar.hasMatch(ch)) {
      c.i++;
    } else if ((ch == '-' || ch == '.') &&
        c.i + 1 < c.s.length &&
        _isIdChar.hasMatch(c.s[c.i + 1]) &&
        // `A-->B`, `A-.->B`: not part of the id.
        !(ch == '-' && 'ox'.contains(c.s[c.i + 1]) && c.i + 2 < c.s.length && !_isIdChar.hasMatch(c.s[c.i + 2]))) {
      c.i++;
    } else {
      break;
    }
  }
  final id = c.s.substring(start, c.i);
  final node = touch(id, cluster);
  for (final (open, close, shape) in _shapes) {
    if (!c.s.startsWith(open, c.i)) continue;
    var j = c.i + open.length;
    String text;
    // Quoted text may contain the closing delimiter.
    final afterWs = c.s.substring(j).trimLeft();
    if (afterWs.startsWith('"')) {
      final q0 = c.s.indexOf('"', j);
      final q1 = c.s.indexOf('"', q0 + 1);
      if (q1 < 0) return null;
      text = c.s.substring(q0, q1 + 1);
      j = q1 + 1;
      while (j < c.s.length && c.s[j] == ' ') {
        j++;
      }
      if (!c.s.startsWith(close, j)) {
        // Trapezoids close with the other slash.
        final alt = close == '/]' ? '\\]' : (close == '\\]' ? '/]' : null);
        if (alt == null || !c.s.startsWith(alt, j)) return null;
        node.shape = shape == NodeShape.parallelogram ? NodeShape.trapezoid : NodeShape.trapezoidAlt;
        node.label = cleanLabel(text);
        c.i = j + alt.length;
        break;
      }
      c.i = j + close.length;
    } else {
      var end = c.s.indexOf(close, j);
      var actual = shape;
      if (shape == NodeShape.parallelogram || shape == NodeShape.parallelogramAlt) {
        final alt = shape == NodeShape.parallelogram ? '\\]' : '/]';
        final altEnd = c.s.indexOf(alt, j);
        if (altEnd >= 0 && (end < 0 || altEnd < end)) {
          end = altEnd;
          actual = shape == NodeShape.parallelogram ? NodeShape.trapezoid : NodeShape.trapezoidAlt;
        }
      }
      if (end < 0) return null;
      text = c.s.substring(j, end);
      c.i = end + close.length;
      node.shape = actual;
      node.label = cleanLabel(text);
      break;
    }
    node.shape = shape;
    node.label = cleanLabel(text);
    break;
  }
  // `@{ shape: … }` (Mermaid 11) is not supported: skip it.
  if (c.s.startsWith('@{', c.i)) {
    final end = c.s.indexOf('}', c.i);
    c.i = end < 0 ? c.s.length : end + 1;
  }
  if (c.s.startsWith(':::', c.i)) {
    c.i += 3;
    final st = c.i;
    while (!c.done && RegExp(r'[\w-]').hasMatch(c.s[c.i])) {
      c.i++;
    }
    node.classes.add(c.s.substring(st, c.i));
  }
  return id;
}

// ================================================================== layout

class FlowLayoutNode {
  FlowLayoutNode(this.node, this.rect, this.textSize);
  final FlowNode node;
  final Rect rect;
  final Size textSize;
}

class FlowLayoutEdge {
  FlowLayoutEdge(this.edge, this.points, this.labelRect);
  final FlowEdge edge;

  /// From the source's border to the target's border.
  final List<Offset> points;
  final Rect? labelRect;
}

class FlowLayoutCluster {
  FlowLayoutCluster(this.cluster, this.rect, this.depth);
  final FlowCluster cluster;
  final Rect rect;
  final int depth;
}

class FlowLayout {
  FlowLayout(this.size, this.nodes, this.edges, this.clusters);
  final Size size;
  final List<FlowLayoutNode> nodes;
  final List<FlowLayoutEdge> edges;
  final List<FlowLayoutCluster> clusters;
}

const double _nodeSep = 36;
const double _rankSep = 56;
const double _clusterPad = 14;
const double _clusterTitle = 22;
const double _margin = 16;
const double fontSizeFlow = 13;

/// Size of a node's box for a text of [t].
Size _nodeSize(NodeShape shape, Size t) {
  const px = 16.0, py = 10.0;
  final w = t.width + px * 2, h = t.height + py * 2;
  switch (shape) {
    case NodeShape.circle:
    case NodeShape.doubleCircle:
      final d = math.max(t.width, t.height) + 24 + (shape == NodeShape.doubleCircle ? 8 : 0);
      return Size(d, d);
    case NodeShape.diamond:
      // A rhombus holds the text box (w×h) when w/2/a + h/2/b <= 1 (a, b:
      // half diagonals). Somewhat flat, so long questions stay compact.
      final b = t.height / 2 + t.width * 0.12 + 12;
      final a = (t.width / 2 + 10) / (1 - (t.height / 2) / b);
      return Size(math.max(a * 2, 48), math.max(b * 2, 40));
    case NodeShape.hexagon:
      return Size(w + h * 0.5, h);
    case NodeShape.parallelogram:
    case NodeShape.parallelogramAlt:
    case NodeShape.trapezoid:
    case NodeShape.trapezoidAlt:
      return Size(w + h * 0.6, h);
    case NodeShape.cylinder:
      return Size(w, h + 14);
    case NodeShape.stadium:
      return Size(w + h * 0.3, h);
    case NodeShape.subroutine:
      return Size(w + 14, h);
    case NodeShape.asymmetric:
      return Size(w + h * 0.35, h);
    default:
      return Size(math.max(w, 48), h);
  }
}

class _V {
  _V(this.id, {this.node, required this.size, this.cluster});
  final int id;
  final FlowNode? node;
  Size size; // in layout space: width = across, height = along
  final String? cluster;
  int rank = 0;
  int order = 0;
  double across = 0;
  double along = 0;
  Size? labelSize; // label dummies
  final List<int> up = []; // predecessors (previous rank)
  final List<int> down = []; // successors (next rank)
}

/// Lays the chart out in ranks (a Sugiyama-style layered layout): cycles
/// broken, ranks by longest path, dummies for long edges and labels,
/// barycenter ordering that keeps subgraphs together, and positions by
/// isotonic regression towards the neighbours.
FlowLayout layoutFlowchart(Flowchart fc, MeasureText measure) {
  final horizontal = fc.direction == FlowDirection.lr || fc.direction == FlowDirection.rl;
  Size toLayout(Size s) => horizontal ? Size(s.height, s.width) : s;

  final vs = <_V>[];
  final index = <String, int>{};
  final textSizes = <String, Size>{};
  for (final n in fc.nodes.values) {
    final t = measure(n.text, fontSize: fontSizeFlow);
    textSizes[n.id] = t;
    index[n.id] = vs.length;
    vs.add(_V(vs.length, node: n, size: toLayout(_nodeSize(n.shape, t)), cluster: n.cluster));
  }

  // Cluster ancestry, for grouping and for the cluster of dummies.
  List<String> chain(String? c) {
    final out = <String>[];
    var cur = c;
    while (cur != null) {
      out.insert(0, cur);
      cur = fc.clusters[cur]?.parent;
    }
    return out;
  }

  String? common(String? a, String? b) {
    final ca = chain(a), cb = chain(b);
    String? r;
    for (var i = 0; i < math.min(ca.length, cb.length); i++) {
      if (ca[i] != cb[i]) break;
      r = ca[i];
    }
    return r;
  }

  // ---- 1. acyclic: DFS, reverse back edges
  final real = <(int, int, int, FlowEdge)>[]; // from, to, minLen, edge
  final selfLoops = <FlowEdge>[];
  for (final e in fc.edges) {
    final a = index[e.from], b = index[e.to];
    if (a == null || b == null) continue;
    if (a == b) {
      selfLoops.add(e);
      continue;
    }
    real.add((a, b, e.length, e));
  }
  final reversed = <int>{};
  {
    final adj = List.generate(vs.length, (_) => <int>[]);
    for (var i = 0; i < real.length; i++) {
      adj[real[i].$1].add(i);
    }
    final state = List.filled(vs.length, 0); // 0 new, 1 on stack, 2 done
    void dfs(int v) {
      state[v] = 1;
      for (final ei in adj[v]) {
        final w = real[ei].$2;
        if (state[w] == 1) {
          reversed.add(ei);
        } else if (state[w] == 0) {
          dfs(w);
        }
      }
      state[v] = 2;
    }

    for (var v = 0; v < vs.length; v++) {
      if (state[v] == 0) dfs(v);
    }
  }
  (int, int) dir(int ei) => reversed.contains(ei) ? (real[ei].$2, real[ei].$1) : (real[ei].$1, real[ei].$2);

  // ---- 2. ranks: longest path (ranks are doubled so every edge has a middle
  // slot for its label), then sources pulled down next to their successors.
  final hasLabels = real.any((e) => e.$4.label != null);
  final k = hasLabels ? 2 : 1;
  {
    final indeg = List.filled(vs.length, 0);
    final outs = List.generate(vs.length, (_) => <int>[]);
    for (var i = 0; i < real.length; i++) {
      final (a, b) = dir(i);
      indeg[b]++;
      outs[a].add(i);
    }
    final queue = [
      for (var v = 0; v < vs.length; v++)
        if (indeg[v] == 0) v,
    ];
    final topo = <int>[];
    while (queue.isNotEmpty) {
      final v = queue.removeAt(0);
      topo.add(v);
      for (final ei in outs[v]) {
        final (_, b) = dir(ei);
        vs[b].rank = math.max(vs[b].rank, vs[v].rank + real[ei].$3 * k);
        if (--indeg[b] == 0) queue.add(b);
      }
    }
    final ins = List.filled(vs.length, 0);
    for (var i = 0; i < real.length; i++) {
      ins[dir(i).$2]++;
    }
    for (final v in topo.reversed) {
      if (ins[v] != 0 || outs[v].isEmpty) continue;
      var m = 1 << 30;
      for (final ei in outs[v]) {
        m = math.min(m, vs[dir(ei).$2].rank - real[ei].$3 * k);
      }
      vs[v].rank = m;
    }
  }

  // ---- 3. chains of dummies for edges spanning several ranks
  final edgeChains = <List<int>>[]; // per real edge, vertex ids from tail to head (layout direction)
  final labelDummy = <int, int>{}; // edge index -> dummy vertex holding its label
  for (var i = 0; i < real.length; i++) {
    final (a, b) = dir(i);
    final e = real[i].$4;
    final cl = common(vs[a].cluster, vs[b].cluster);
    final path = [a];
    final span = vs[b].rank - vs[a].rank;
    final mid = vs[a].rank + (span ~/ 2);
    for (var r = vs[a].rank + 1; r < vs[b].rank; r++) {
      final d = _V(vs.length, size: Size.zero, cluster: cl)..rank = r;
      if (e.label != null && r == mid) {
        final t = measure(e.label!, fontSize: fontSizeFlow - 1);
        final ls = Size(t.width + 10, t.height + 6);
        d.labelSize = ls;
        d.size = toLayout(ls);
        labelDummy[i] = d.id;
      }
      vs.add(d);
      path.add(d.id);
    }
    path.add(b);
    for (var j = 0; j + 1 < path.length; j++) {
      vs[path[j]].down.add(path[j + 1]);
      vs[path[j + 1]].up.add(path[j]);
    }
    edgeChains.add(path);
  }

  // Normalize ranks to start at 0 and build layers.
  final minRank = vs.isEmpty ? 0 : vs.map((v) => v.rank).reduce(math.min);
  for (final v in vs) {
    v.rank -= minRank;
  }
  final maxRank = vs.isEmpty ? 0 : vs.map((v) => v.rank).reduce(math.max);
  final layers = List.generate(maxRank + 1, (_) => <int>[]);
  // Initial order: BFS from the sources, in declaration order.
  {
    final seen = <int>{};
    final queue = <int>[];
    for (final v in vs) {
      if (v.node != null && v.up.isEmpty) queue.add(v.id);
    }
    for (final v in vs) {
      if (v.node != null) queue.add(v.id);
    }
    while (queue.isNotEmpty) {
      final v = queue.removeAt(0);
      if (!seen.add(v)) continue;
      layers[vs[v].rank].add(v);
      queue.addAll(vs[v].down);
    }
    for (final v in vs) {
      if (seen.add(v.id)) layers[v.rank].add(v.id);
    }
  }
  void renumber() {
    for (final l in layers) {
      for (var i = 0; i < l.length; i++) {
        vs[l[i]].order = i;
      }
    }
  }

  renumber();

  // ---- 4. ordering: barycenter sweeps, subgraphs kept contiguous
  final chains = {for (final v in vs) v.id: chain(v.cluster)};
  void sortLayer(List<int> layer, bool useUp) {
    final bc = <int, double>{};
    for (final v in layer) {
      final ns = useUp ? vs[v].up : vs[v].down;
      bc[v] = ns.isEmpty ? vs[v].order.toDouble() : ns.map((n) => vs[n].order).reduce((a, b) => a + b) / ns.length;
    }
    // Barycenter of each (cluster, depth) group in this layer.
    final groupSum = <String, double>{}, groupN = <String, int>{};
    for (final v in layer) {
      for (final c in chains[v]!) {
        groupSum[c] = (groupSum[c] ?? 0) + bc[v]!;
        groupN[c] = (groupN[c] ?? 0) + 1;
      }
    }
    double keyAt(int v, int depth) {
      final ch = chains[v]!;
      if (depth < ch.length) return groupSum[ch[depth]]! / groupN[ch[depth]]!;
      return bc[v]!;
    }

    layer.sort((a, b) {
      final ca = chains[a]!, cb = chains[b]!;
      var d = 0;
      while (d < ca.length && d < cb.length && ca[d] == cb[d]) {
        d++;
      }
      final ka = keyAt(a, d), kb = keyAt(b, d);
      if (ka != kb) return ka.compareTo(kb);
      // Same key: keep clusters apart deterministically.
      final ga = d < ca.length ? ca[d] : '', gb = d < cb.length ? cb[d] : '';
      if (ga != gb) return ga.compareTo(gb);
      return vs[a].order.compareTo(vs[b].order);
    });
  }

  int crossings() {
    var n = 0;
    for (var r = 0; r + 1 < layers.length; r++) {
      final es = <(int, int)>[];
      for (final v in layers[r]) {
        for (final w in vs[v].down) {
          es.add((vs[v].order, vs[w].order));
        }
      }
      for (var i = 0; i < es.length; i++) {
        for (var j = i + 1; j < es.length; j++) {
          if ((es[i].$1 - es[j].$1) * (es[i].$2 - es[j].$2) < 0) n++;
        }
      }
    }
    return n;
  }

  var best = [for (final l in layers) List.of(l)];
  var bestCross = crossings();
  for (var it = 0; it < 24 && bestCross > 0; it++) {
    if (it.isEven) {
      for (var r = 1; r < layers.length; r++) {
        sortLayer(layers[r], true);
        renumber();
      }
    } else {
      for (var r = layers.length - 2; r >= 0; r--) {
        sortLayer(layers[r], false);
        renumber();
      }
    }
    final c = crossings();
    if (c < bestCross) {
      bestCross = c;
      best = [for (final l in layers) List.of(l)];
    }
  }
  for (var r = 0; r < layers.length; r++) {
    layers[r]
      ..clear()
      ..addAll(best[r]);
  }
  renumber();

  // ---- 5. across positions
  // Minimum distance between neighbours, larger where subgraphs change.
  double gap(int a, int b) {
    final ca = chains[a]!, cb = chains[b]!;
    var same = 0;
    while (same < ca.length && same < cb.length && ca[same] == cb[same]) {
      same++;
    }
    // Borders crossed between them: clusters left (their far side) and
    // entered (their near side, which in LR holds the title).
    final leaving = ca.length - same, entering = cb.length - same;
    final dummyGap = vs[a].node == null && vs[b].node == null ? 12.0 : _nodeSep;
    final borders = leaving * _clusterPad + entering * (_clusterPad + (horizontal ? _clusterTitle : 0));
    return vs[a].size.width / 2 + vs[b].size.width / 2 + dummyGap + borders;
  }

  for (final l in layers) {
    var x = 0.0;
    for (var i = 0; i < l.length; i++) {
      if (i > 0) x += gap(l[i - 1], l[i]);
      vs[l[i]].across = x;
    }
  }

  void place(List<int> layer, List<double> desired, List<double> weight) {
    final n = layer.length;
    if (n == 0) return;
    final off = List.filled(n, 0.0);
    for (var i = 1; i < n; i++) {
      off[i] = off[i - 1] + gap(layer[i - 1], layer[i]);
    }
    // Isotonic regression (pool adjacent violators) on desired - offset.
    final vals = <double>[], ws = <double>[], counts = <int>[];
    for (var i = 0; i < n; i++) {
      vals.add(desired[i] - off[i]);
      ws.add(weight[i]);
      counts.add(1);
      while (vals.length > 1 && vals[vals.length - 2] > vals.last) {
        final w = ws[ws.length - 2] + ws.last;
        final v = (vals[vals.length - 2] * ws[ws.length - 2] + vals.last * ws.last) / w;
        final c = counts[counts.length - 2] + counts.last;
        vals
          ..removeLast()
          ..last = v;
        ws
          ..removeLast()
          ..last = w;
        counts
          ..removeLast()
          ..last = c;
      }
    }
    var i = 0;
    for (var b = 0; b < vals.length; b++) {
      for (var j = 0; j < counts[b]; j++, i++) {
        vs[layer[i]].across = vals[b] + off[i];
      }
    }
  }

  void sweep(bool useUp, bool both) {
    final order = useUp
        ? List.generate(layers.length, (i) => i)
        : List.generate(layers.length, (i) => layers.length - 1 - i);
    for (final r in order) {
      final l = layers[r];
      final desired = <double>[], weight = <double>[];
      for (final v in l) {
        final ns = both ? [...vs[v].up, ...vs[v].down] : (useUp ? vs[v].up : vs[v].down);
        if (ns.isEmpty) {
          desired.add(vs[v].across);
          weight.add(0.2);
        } else {
          final xs = ns.map((n) => vs[n].across).toList()..sort();
          final med = xs.length.isOdd ? xs[xs.length ~/ 2] : (xs[xs.length ~/ 2 - 1] + xs[xs.length ~/ 2]) / 2;
          desired.add(med);
          // Dummies pull harder: long edges come out straight.
          weight.add(vs[v].node == null ? 4 : 1 + ns.length * 0.5);
        }
      }
      place(l, desired, weight);
    }
  }

  for (var it = 0; it < 10; it++) {
    sweep(it.isEven, false);
  }
  sweep(true, true);
  sweep(false, true);

  // ---- 6. along positions
  final rankAlong = List.filled(layers.length, 0.0);
  final rankExtent = [for (final l in layers) l.fold<double>(0, (m, v) => math.max(m, vs[v].size.height))];
  final sep = _rankSep / k;
  // Room for subgraph borders (and titles) between ranks: a cluster starting
  // at rank R needs its top border before R, one ending at r its bottom
  // border after r; nested clusters stack.
  final extraBefore = List.filled(layers.length, 0.0);
  final extraAfter = List.filled(layers.length, 0.0);
  if (fc.clusters.isNotEmpty) {
    final minR = <String, int>{}, maxR = <String, int>{};
    for (final v in vs) {
      if (v.node == null) continue;
      for (final c in chains[v.id]!) {
        minR[c] = math.min(minR[c] ?? v.rank, v.rank);
        maxR[c] = math.max(maxR[c] ?? v.rank, v.rank);
      }
    }
    final startTitle = fc.direction == FlowDirection.tb ? _clusterTitle : 0.0;
    final endTitle = fc.direction == FlowDirection.bt ? _clusterTitle : 0.0;
    for (final v in vs) {
      if (v.node == null) continue;
      final ch = chains[v.id]!;
      final starting = ch.where((c) => minR[c] == v.rank).length;
      final ending = ch.where((c) => maxR[c] == v.rank).length;
      extraBefore[v.rank] = math.max(extraBefore[v.rank], starting * (_clusterPad + startTitle));
      extraAfter[v.rank] = math.max(extraAfter[v.rank], ending * (_clusterPad + endTitle));
    }
  }
  var pos = 0.0;
  for (var r = 0; r < layers.length; r++) {
    if (r > 0) pos += sep + extraAfter[r - 1] + extraBefore[r];
    rankAlong[r] = pos + rankExtent[r] / 2;
    pos += rankExtent[r];
  }
  for (final v in vs) {
    v.along = rankAlong[v.rank];
  }

  // ---- 7. to screen coordinates
  final minAcross = vs.isEmpty ? 0.0 : vs.map((v) => v.across - v.size.width / 2).reduce(math.min);
  final totalAlong = pos;
  final reverse = fc.direction == FlowDirection.bt || fc.direction == FlowDirection.rl;
  Offset toScreen(double across, double along) {
    final a = across - minAcross;
    final l = reverse ? totalAlong - along : along;
    return horizontal ? Offset(l, a) : Offset(a, l);
  }

  Rect rectOf(_V v) {
    final c = toScreen(v.across, v.along);
    final s = horizontal ? Size(v.size.height, v.size.width) : v.size;
    return Rect.fromCenter(center: c, width: s.width, height: s.height);
  }

  // Clusters: bounds of their nodes (and inner clusters), padded.
  final clusterRects = <String, Rect>{};
  final depthOf = <String, int>{};
  Rect? boundsOf(String id) {
    if (clusterRects.containsKey(id)) return clusterRects[id];
    Rect? r;
    for (final n in fc.clusters[id]!.nodes) {
      final i = index[n];
      if (i == null) continue;
      final nr = rectOf(vs[i]);
      r = r == null ? nr : r.expandToInclude(nr);
    }
    for (final child in fc.clusters.values) {
      if (child.parent != id) continue;
      final cr = boundsOf(child.id);
      if (cr != null) r = r == null ? cr : r.expandToInclude(cr);
    }
    if (r != null) {
      r = Rect.fromLTRB(
        r.left - _clusterPad,
        r.top - _clusterPad - _clusterTitle,
        r.right + _clusterPad,
        r.bottom + _clusterPad,
      );
      clusterRects[id] = r;
    }
    return r;
  }

  for (final c in fc.clusters.keys) {
    boundsOf(c);
    depthOf[c] = chain(c).length;
  }

  // Everything, then shift by the margin (clusters can stick out).
  Rect? all;
  final nodeRects = <int, Rect>{};
  for (final v in vs) {
    if (v.node == null && v.labelSize == null) continue;
    final r = rectOf(v);
    nodeRects[v.id] = r;
    all = all == null ? r : all.expandToInclude(r);
  }
  for (final r in clusterRects.values) {
    all = all == null ? r : all.expandToInclude(r);
  }
  all ??= Rect.zero;
  final shift = Offset(_margin - all.left, _margin - all.top);

  final outNodes = <FlowLayoutNode>[
    for (final v in vs)
      if (v.node != null) FlowLayoutNode(v.node!, nodeRects[v.id]!.shift(shift), textSizes[v.node!.id]!),
  ];
  final byId = {for (final n in outNodes) n.node.id: n};

  Offset clip(FlowLayoutNode n, Offset toward) => switch (n.node.shape) {
    NodeShape.diamond => clipToDiamond(n.rect, toward),
    NodeShape.circle || NodeShape.doubleCircle => clipToEllipse(n.rect, toward),
    _ => clipToRect(n.rect, toward),
  };

  final outEdges = <FlowLayoutEdge>[];
  for (var i = 0; i < real.length; i++) {
    final path = edgeChains[i];
    final pts = <Offset>[for (final v in path) toScreen(vs[v].across, vs[v].along) + shift];
    final a = byId[vs[path.first].node!.id]!, b = byId[vs[path.last].node!.id]!;
    if (pts.length == 2) {
      // Straight between ranks: go from rank border to rank border so the
      // edge leaves through the side that faces the next rank.
      pts[0] = clip(a, pts[1]);
      pts[1] = clip(b, pts[0]);
    } else {
      pts[0] = clip(a, pts[1]);
      pts[pts.length - 1] = clip(b, pts[pts.length - 2]);
    }
    final ordered = reversed.contains(i) ? pts.reversed.toList() : pts;
    final ld = labelDummy[i];
    Rect? lr;
    if (ld != null) {
      final s = vs[ld].labelSize!;
      lr = Rect.fromCenter(center: toScreen(vs[ld].across, vs[ld].along) + shift, width: s.width, height: s.height);
    }
    outEdges.add(FlowLayoutEdge(real[i].$4, ordered, lr));
  }
  for (final e in selfLoops) {
    final n = byId[e.from]!;
    final r = n.rect;
    final p0 = Offset(r.right, r.center.dy - 6);
    final p3 = Offset(r.right, r.center.dy + 6);
    outEdges.add(
      FlowLayoutEdge(e, [p0, Offset(r.right + 26, r.center.dy - 14), Offset(r.right + 26, r.center.dy + 14), p3], null),
    );
  }

  final outClusters = [
    for (final e in clusterRects.entries) FlowLayoutCluster(fc.clusters[e.key]!, e.value.shift(shift), depthOf[e.key]!),
  ]..sort((a, b) => a.depth.compareTo(b.depth));

  var w = all.width + _margin * 2, h = all.height + _margin * 2;
  if (selfLoops.isNotEmpty) w += 30;
  return FlowLayout(Size(w, h), outNodes, outEdges, outClusters);
}
