import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'diagram_common.dart';

// =================================================================== model

class SeqParticipant {
  SeqParticipant(this.id, this.label, {this.actor = false});
  final String id;
  String label;
  bool actor;
}

enum SeqLine { solid, dotted }

enum SeqHead { none, arrow, cross, open }

sealed class SeqEvent {
  const SeqEvent(this.line);
  final int line;
}

class SeqMessage extends SeqEvent {
  const SeqMessage(
    super.line, {
    required this.from,
    required this.to,
    required this.text,
    required this.style,
    required this.head,
    this.both = false,
    this.activate = false,
    this.deactivate = false,
  });
  final String from;
  final String to;
  final String text;
  final SeqLine style;
  final SeqHead head;

  /// `<<->>`: arrows at both ends.
  final bool both;

  /// `A->>+B`: activates B. `A-->>-B`: deactivates A.
  final bool activate;
  final bool deactivate;
}

enum NotePlacement { left, right, over }

class SeqNote extends SeqEvent {
  const SeqNote(super.line, this.placement, this.actors, this.text);
  final NotePlacement placement;
  final List<String> actors;
  final String text;
}

class SeqActivation extends SeqEvent {
  const SeqActivation(super.line, this.actor, this.on);
  final String actor;
  final bool on;
}

/// `loop`, `alt`, `opt`, `par`, `critical`, `break`, `rect`.
class SeqBlockStart extends SeqEvent {
  const SeqBlockStart(super.line, this.kind, this.label, {this.color});
  final String kind;
  final String label;
  final int? color;
}

/// `else`, `and`, `option`.
class SeqBlockElse extends SeqEvent {
  const SeqBlockElse(super.line, this.label);
  final String label;
}

class SeqBlockEnd extends SeqEvent {
  const SeqBlockEnd(super.line);
}

class SequenceDiagram {
  final List<SeqParticipant> participants = [];
  final List<SeqEvent> events = [];
  final List<DiagramIssue> issues = [];
  bool autonumber = false;
  String? title;

  SeqParticipant? byId(String id) {
    for (final p in participants) {
      if (p.id == id) return p;
    }
    return null;
  }
}

// ================================================================== parser

const _blockKinds = {'loop', 'alt', 'opt', 'par', 'critical', 'break', 'rect'};
const _elseKinds = {'else', 'and', 'option'};

final _participantRe = RegExp(r'^(?:create\s+)?(participant|actor)\s+(.+?)(?:\s+as\s+(.+))?$');
// Longest arrows first.
final _messageRe = RegExp(r'^(.+?)\s*(<<-->>|<<->>|-->>|->>|-->|->|--x|-x|--\)|-\))\s*([+-]?)\s*(.+?)\s*:(.*)$');
final _noteRe = RegExp(r'^note\s+(left of|right of|over)\s+([^:]+?)\s*:(.*)$', caseSensitive: false);

/// Parses the `sequenceDiagram` subset of Mermaid.
SequenceDiagram parseSequence(String source) {
  final sd = SequenceDiagram();
  var headerSeen = false;
  var depth = 0;
  // `box … end` groups participants: kept apart from the message blocks.
  final boxStack = <bool>[];

  SeqParticipant touch(String id) {
    final p = sd.byId(id);
    if (p != null) return p;
    final n = SeqParticipant(id, id);
    sd.participants.add(n);
    return n;
  }

  for (final (lineNo, raw) in sourceLines(source)) {
    final s = raw.endsWith(';') ? raw.substring(0, raw.length - 1).trim() : raw;
    if (!headerSeen) {
      headerSeen = true;
      if (s.split(RegExp(r'\s+')).first == 'sequenceDiagram') continue;
      sd.issues.add(DiagramIssue(lineNo, 'Se esperaba "sequenceDiagram" al comienzo'));
    }
    final word = s.split(RegExp(r'\s+')).first;
    final rest = s.substring(word.length).trim();

    if (word == 'autonumber') {
      sd.autonumber = true;
      continue;
    }
    if (word == 'title' || word == 'title:') {
      sd.title = cleanLabel(rest.startsWith(':') ? rest.substring(1) : rest);
      continue;
    }
    if (word == 'box') {
      boxStack.add(true);
      continue;
    }
    if (word == 'destroy' || word == 'links' || word == 'link' || word == 'properties' || word == 'details') {
      continue;
    }
    if (word == 'activate' || word == 'deactivate') {
      if (rest.isEmpty) {
        sd.issues.add(DiagramIssue(lineNo, 'Falta el participante'));
      } else {
        touch(rest);
        sd.events.add(SeqActivation(lineNo, rest, word == 'activate'));
      }
      continue;
    }
    if (word == 'end') {
      if (depth > 0) {
        depth--;
        sd.events.add(SeqBlockEnd(lineNo));
      } else if (boxStack.isNotEmpty) {
        boxStack.removeLast();
      } else {
        sd.issues.add(DiagramIssue(lineNo, '"end" sin bloque abierto'));
      }
      continue;
    }
    if (_blockKinds.contains(word)) {
      depth++;
      int? color;
      var label = rest;
      if (word == 'rect') {
        color = parseCssColor(rest);
        label = '';
      }
      sd.events.add(SeqBlockStart(lineNo, word, cleanLabel(label), color: color));
      continue;
    }
    if (_elseKinds.contains(word)) {
      if (depth == 0) {
        sd.issues.add(DiagramIssue(lineNo, '"$word" fuera de un bloque'));
      } else {
        sd.events.add(SeqBlockElse(lineNo, cleanLabel(rest)));
      }
      continue;
    }
    final pm = _participantRe.firstMatch(s);
    if (pm != null) {
      final id = pm.group(2)!.trim();
      final p = touch(id);
      p.actor = pm.group(1) == 'actor';
      if (pm.group(3) != null) p.label = cleanLabel(pm.group(3)!);
      continue;
    }
    final nm = _noteRe.firstMatch(s);
    if (nm != null) {
      final placement = switch (nm.group(1)!.toLowerCase()) {
        'left of' => NotePlacement.left,
        'right of' => NotePlacement.right,
        _ => NotePlacement.over,
      };
      final actors = [for (final a in nm.group(2)!.split(',')) a.trim()].where((a) => a.isNotEmpty).toList();
      for (final a in actors) {
        touch(a);
      }
      sd.events.add(SeqNote(lineNo, placement, actors, cleanLabel(nm.group(3)!)));
      continue;
    }
    final mm = _messageRe.firstMatch(s);
    if (mm != null) {
      final arrow = mm.group(2)!;
      final from = mm.group(1)!.trim(), to = mm.group(4)!.trim();
      touch(from);
      touch(to);
      final mod = mm.group(3)!;
      sd.events.add(
        SeqMessage(
          lineNo,
          from: from,
          to: to,
          text: cleanLabel(mm.group(5)!),
          style: arrow.startsWith('--') || arrow.startsWith('<<--') ? SeqLine.dotted : SeqLine.solid,
          head: arrow.endsWith('>>')
              ? SeqHead.arrow
              : arrow.endsWith('x')
              ? SeqHead.cross
              : arrow.endsWith(')')
              ? SeqHead.open
              : SeqHead.none,
          both: arrow.startsWith('<<'),
          activate: mod == '+',
          deactivate: mod == '-',
        ),
      );
      continue;
    }
    sd.issues.add(DiagramIssue(lineNo, 'No entiendo "${s.length > 40 ? '${s.substring(0, 40)}…' : s}"'));
  }
  if (!headerSeen) sd.issues.add(const DiagramIssue(1, 'El diagrama está vacío'));
  if (depth > 0) sd.issues.add(DiagramIssue(sourceLines(source).lastOrNull?.$1 ?? 1, 'Falta "end" de un bloque'));
  return sd;
}

// ================================================================== layout

class SeqLayoutParticipant {
  SeqLayoutParticipant(this.participant, this.top, this.bottom, this.x);
  final SeqParticipant participant;
  final Rect top;
  final Rect bottom;
  final double x;
}

class SeqLayoutMessage {
  SeqLayoutMessage(this.message, this.start, this.end, this.labelRect, this.number, {this.selfLoop = false});
  final SeqMessage message;
  final Offset start;
  final Offset end;
  final Rect labelRect;
  final int? number;
  final bool selfLoop;
}

class SeqLayoutNote {
  SeqLayoutNote(this.note, this.rect);
  final SeqNote note;
  final Rect rect;
}

class SeqLayoutActivation {
  SeqLayoutActivation(this.rect);
  final Rect rect;
}

class SeqLayoutBlock {
  SeqLayoutBlock(this.start, this.rect, this.sections, this.depth);
  final SeqBlockStart start;
  final Rect rect;

  /// (y of the dashed separator, label) for each `else` / `and`.
  final List<(double, String)> sections;
  final int depth;
}

class SequenceLayout {
  SequenceLayout(
    this.size,
    this.participants,
    this.messages,
    this.notes,
    this.activations,
    this.blocks,
    this.lifelineTop,
    this.lifelineBottom,
  );
  final Size size;
  final List<SeqLayoutParticipant> participants;
  final List<SeqLayoutMessage> messages;
  final List<SeqLayoutNote> notes;
  final List<SeqLayoutActivation> activations;
  final List<SeqLayoutBlock> blocks;
  final double lifelineTop;
  final double lifelineBottom;
}

const double fontSizeSeq = 13;
const double _margin = 16;
const double _boxPadX = 16;
const double _boxPadY = 10;
const double _actorGap = 40;
const double _activationWidth = 10;
const double _noteGap = 8;
const double _selfLoopWidth = 34;

/// Columns sized so every label fits between its participants; rows go down
/// event by event.
SequenceLayout layoutSequence(SequenceDiagram sd, MeasureText measure) {
  final ps = sd.participants;
  final n = ps.length;
  final col = {for (var i = 0; i < n; i++) ps[i].id: i};

  // ---- header boxes
  final boxSizes = <Size>[];
  for (final p in ps) {
    final t = measure(p.label, bold: true, fontSize: fontSizeSeq);
    final w = math.max(t.width + _boxPadX * 2, 80.0);
    boxSizes.add(Size(w, t.height + _boxPadY * 2 + (p.actor ? 26 : 0)));
  }
  final headerH = boxSizes.fold<double>(0, (m, s) => math.max(m, s.height));

  // ---- column spacing: gap[i] = distance between centers of i and i+1.
  final gaps = List.generate(math.max(0, n - 1), (i) => boxSizes[i].width / 2 + boxSizes[i + 1].width / 2 + _actorGap);
  var leftExtra = 0.0, rightExtra = 0.0;

  // Requires center(b) - center(a) >= need (a < b): grows the last gap.
  void require(int a, int b, double need) {
    if (a >= b) return;
    var have = 0.0;
    for (var i = a; i < b; i++) {
      have += gaps[i];
    }
    if (have < need) gaps[b - 1] += need - have;
  }

  for (final e in sd.events) {
    switch (e) {
      case SeqMessage():
        final t = measure(e.text, fontSize: fontSizeSeq - 0.5);
        final a = col[e.from]!, b = col[e.to]!;
        if (a == b) {
          final need = t.width + _selfLoopWidth + 16;
          if (a < n - 1) {
            require(a, a + 1, need);
          } else {
            rightExtra = math.max(rightExtra, need - boxSizes[a].width / 2);
          }
        } else {
          require(math.min(a, b), math.max(a, b), t.width + 36 + (sd.autonumber ? 22 : 0));
        }
      case SeqNote():
        final t = measure(e.text, fontSize: fontSizeSeq - 0.5);
        final w = t.width + 20;
        final i = col[e.actors.first]!;
        switch (e.placement) {
          case NotePlacement.left:
            if (i > 0) {
              require(i - 1, i, w + _noteGap * 2 + 20);
            } else {
              leftExtra = math.max(leftExtra, w + _noteGap - boxSizes[0].width / 2);
            }
          case NotePlacement.right:
            if (i < n - 1) {
              require(i, i + 1, w + _noteGap * 2 + 20);
            } else {
              rightExtra = math.max(rightExtra, w + _noteGap - boxSizes[i].width / 2);
            }
          case NotePlacement.over:
            if (e.actors.length > 1) {
              final j = col[e.actors.last]!;
              require(math.min(i, j), math.max(i, j), w - 40);
            } else {
              final half = w / 2;
              if (i > 0) require(i - 1, i, half + 30);
              if (i < n - 1) require(i, i + 1, half + 30);
              if (i == 0) leftExtra = math.max(leftExtra, half - boxSizes[0].width / 2);
              if (i == n - 1) rightExtra = math.max(rightExtra, half - boxSizes[i].width / 2);
            }
        }
      default:
        break;
    }
  }

  // Blocks need a margin on the sides for their frames.
  var maxDepth = 0, d = 0;
  for (final e in sd.events) {
    if (e is SeqBlockStart) maxDepth = math.max(maxDepth, ++d);
    if (e is SeqBlockEnd) d--;
  }
  final framePad = 10.0 * maxDepth;
  final x0 = _margin + math.max(0.0, leftExtra) + framePad + (n > 0 ? boxSizes[0].width / 2 : 0);
  final xs = <double>[];
  var x = x0;
  for (var i = 0; i < n; i++) {
    if (i > 0) x += gaps[i - 1];
    xs.add(x);
  }

  // ---- rows
  var y = _margin + headerH + 18;
  final messages = <SeqLayoutMessage>[];
  final notes = <SeqLayoutNote>[];
  final activations = <SeqLayoutActivation>[];
  final blocks = <SeqLayoutBlock>[];
  final active = {for (final p in ps) p.id: <double>[]}; // start y of each open activation

  double actX(String id, {required bool fromLeft}) {
    // Edge of the innermost activation box on the side facing the other end.
    final depth = active[id]!.length;
    if (depth == 0) return xs[col[id]!];
    final center = xs[col[id]!] + (depth - 1) * (_activationWidth / 2);
    return center + (fromLeft ? -_activationWidth / 2 : _activationWidth / 2);
  }

  void startAct(String id, double at) => active[id]!.add(at);
  void endAct(String id, double at) {
    final stack = active[id]!;
    if (stack.isEmpty) return;
    final start = stack.removeLast();
    final depth = stack.length;
    final cx = xs[col[id]!] + depth * (_activationWidth / 2);
    activations.add(
      SeqLayoutActivation(
        Rect.fromLTRB(cx - _activationWidth / 2, start, cx + _activationWidth / 2, math.max(at, start + 8)),
      ),
    );
  }

  // Open blocks: (start event, top y, min x, max x, sections, depth).
  final open = <_OpenBlock>[];
  void touchX(double a, double b) {
    for (final o in open) {
      o.minX = math.min(o.minX, a);
      o.maxX = math.max(o.maxX, b);
    }
  }

  var number = 0;
  for (final e in sd.events) {
    switch (e) {
      case SeqMessage():
        number++;
        final a = col[e.from]!, b = col[e.to]!;
        final t = measure(e.text, fontSize: fontSizeSeq - 0.5);
        if (a == b) {
          final top = y + t.height + 4;
          final sx = actX(e.from, fromLeft: false);
          final lr = Rect.fromLTWH(sx + _selfLoopWidth + 6, y, t.width, t.height);
          messages.add(
            SeqLayoutMessage(
              e,
              Offset(sx, top),
              Offset(sx, top + 22),
              lr,
              sd.autonumber ? number : null,
              selfLoop: true,
            ),
          );
          touchX(xs[a] - 10, lr.right + 6);
          if (e.activate) startAct(e.to, top + 22);
          if (e.deactivate) endAct(e.from, top + 22);
          y = top + 22 + 18;
        } else {
          final lineY = y + t.height + 6;
          final rightward = b > a;
          final sx = actX(e.from, fromLeft: !rightward);
          if (e.activate) startAct(e.to, lineY);
          final ex = actX(e.to, fromLeft: rightward);
          final mid = (xs[a] + xs[b]) / 2;
          final lr = Rect.fromCenter(center: Offset(mid, y + t.height / 2), width: t.width, height: t.height);
          messages.add(SeqLayoutMessage(e, Offset(sx, lineY), Offset(ex, lineY), lr, sd.autonumber ? number : null));
          touchX(math.min(xs[a], xs[b]) - 10, math.max(xs[a], xs[b]) + 10);
          if (e.deactivate) endAct(e.from, lineY);
          y = lineY + 20;
        }
      case SeqNote():
        final t = measure(e.text, fontSize: fontSizeSeq - 0.5);
        final w = t.width + 20, h = t.height + 14;
        final i = col[e.actors.first]!;
        Rect r;
        switch (e.placement) {
          case NotePlacement.left:
            r = Rect.fromLTWH(xs[i] - _noteGap - w, y, w, h);
          case NotePlacement.right:
            r = Rect.fromLTWH(xs[i] + _noteGap, y, w, h);
          case NotePlacement.over:
            if (e.actors.length > 1) {
              final j = col[e.actors.last]!;
              final l = math.min(xs[i], xs[j]) - 24, rr = math.max(xs[i], xs[j]) + 24;
              final width = math.max(rr - l, w);
              r = Rect.fromLTWH((l + rr) / 2 - width / 2, y, width, h);
            } else {
              r = Rect.fromCenter(center: Offset(xs[i], y + h / 2), width: math.max(w, 60), height: h);
            }
        }
        notes.add(SeqLayoutNote(e, r));
        touchX(r.left, r.right);
        y += h + 12;
      case SeqActivation():
        if (e.on) {
          startAct(e.actor, y - 6);
        } else {
          endAct(e.actor, y - 6);
        }
      case SeqBlockStart():
        final t = measure(e.label.isEmpty ? e.kind : '[${e.label}]', fontSize: fontSizeSeq - 1);
        open.add(_OpenBlock(e, y, open.length, t.height));
        y += t.height + 16;
      case SeqBlockElse():
        if (open.isNotEmpty) {
          final t = measure(e.label.isEmpty ? ' ' : '[${e.label}]', fontSize: fontSizeSeq - 1);
          open.last.sections.add((y, e.label));
          y += t.height + 14;
        }
      case SeqBlockEnd():
        if (open.isNotEmpty) {
          final o = open.removeLast();
          final pad = 10.0 * (maxDepth - o.depth);
          var l = o.minX - pad, r = o.maxX + pad;
          if (l > r) {
            l = xs.isEmpty ? _margin : xs.first - 40;
            r = xs.isEmpty ? _margin + 80 : xs.last + 40;
          }
          // The kind tab plus the label must fit.
          final labelW =
              measure(o.start.kind, bold: true, fontSize: fontSizeSeq - 1).width +
              24 +
              (o.start.label.isEmpty ? 0 : measure('[${o.start.label}]', fontSize: fontSizeSeq - 1).width + 12);
          if (r - l < labelW) r = l + labelW;
          blocks.add(SeqLayoutBlock(o.start, Rect.fromLTRB(l, o.top, r, y + 4), o.sections, o.depth));
          // The parent frame contains this one.
          for (final p in open) {
            p.minX = math.min(p.minX, l - 10);
            p.maxX = math.max(p.maxX, r + 10);
          }
          y += 14;
        }
    }
  }
  // Activations still open run to the end.
  for (final p in ps) {
    while (active[p.id]!.isNotEmpty) {
      endAct(p.id, y);
    }
  }

  final lifelineTop = _margin + headerH;
  final lifelineBottom = y + 6;
  final parts = <SeqLayoutParticipant>[
    for (var i = 0; i < n; i++)
      SeqLayoutParticipant(
        ps[i],
        Rect.fromCenter(
          center: Offset(xs[i], _margin + headerH - boxSizes[i].height / 2),
          width: boxSizes[i].width,
          height: boxSizes[i].height,
        ),
        Rect.fromCenter(
          center: Offset(xs[i], lifelineBottom + boxSizes[i].height / 2),
          width: boxSizes[i].width,
          height: boxSizes[i].height,
        ),
        xs[i],
      ),
  ];

  // Overall bounds.
  var right = n == 0 ? _margin + 100 : xs.last + boxSizes.last.width / 2;
  var left = n == 0 ? _margin : xs.first - boxSizes.first.width / 2;
  for (final m in messages) {
    right = math.max(right, m.labelRect.right);
  }
  for (final no in notes) {
    right = math.max(right, no.rect.right);
    left = math.min(left, no.rect.left);
  }
  for (final b in blocks) {
    right = math.max(right, b.rect.right);
    left = math.min(left, b.rect.left);
  }
  final bottom = lifelineBottom + headerH;
  var shift = _margin - left;
  if (shift.abs() < 0.5) shift = 0;
  Rect sh(Rect r) => r.shift(Offset(shift, 0));
  Offset so(Offset o) => o + Offset(shift, 0);
  return SequenceLayout(
    Size(right - left + _margin * 2, bottom + _margin),
    [for (final p in parts) SeqLayoutParticipant(p.participant, sh(p.top), sh(p.bottom), p.x + shift)],
    [
      for (final m in messages)
        SeqLayoutMessage(m.message, so(m.start), so(m.end), sh(m.labelRect), m.number, selfLoop: m.selfLoop),
    ],
    [for (final no in notes) SeqLayoutNote(no.note, sh(no.rect))],
    [for (final a in activations) SeqLayoutActivation(sh(a.rect))],
    [for (final b in blocks) SeqLayoutBlock(b.start, sh(b.rect), b.sections, b.depth)],
    lifelineTop,
    lifelineBottom,
  );
}

class _OpenBlock {
  _OpenBlock(this.start, this.top, this.depth, this.labelHeight);
  final SeqBlockStart start;
  final double top;
  final int depth;
  final double labelHeight;
  double minX = double.infinity;
  double maxX = double.negativeInfinity;
  final List<(double, String)> sections = [];
}
