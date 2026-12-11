import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:patchdeck/diagrams/diagram_common.dart';
import 'package:patchdeck/diagrams/flowchart.dart';
import 'package:patchdeck/diagrams/sequence.dart';
import 'package:patchdeck/models/diagram.dart';
import 'package:patchdeck/models/review.dart';
import 'package:patchdeck/state/sync_merge.dart';

/// 7 px per character, 16 px per line.
Size fakeMeasure(String text, {bool bold = false, double fontSize = 13}) {
  final lines = text.split('\n');
  final w = lines.map((l) => l.length).fold(0, (a, b) => a > b ? a : b);
  return Size(w * 7.0, lines.length * 16.0);
}

void main() {
  test('diagram kind comes from the first line', () {
    expect(diagramKindOf('flowchart LR\nA-->B'), DiagramKind.flowchart);
    expect(diagramKindOf('%% c\n\ngraph TD;A-->B'), DiagramKind.flowchart);
    expect(diagramKindOf('---\ntitle: x\n---\nsequenceDiagram\nA->>B: hi'), DiagramKind.sequence);
    expect(diagramKindOf('classDiagram'), DiagramKind.unknown);
    expect(diagramKindOf(''), DiagramKind.unknown);
  });

  group('flowchart parser', () {
    test('shapes, labels and chains', () {
      final fc = parseFlowchart('''
flowchart LR
  A[Start] --> B{Is it?}
  B -->|Yes| C(Round) --> D([Stadium])
  B -- No --> E[(DB)]
  E -.-> F((Circle)) ==> G{{Hex}}
  F --- H[/In/] & I[\\Out\\]
  J>Flag] --x K[[Sub]]
  L["quoted [x] text"] --o M[/trap\\]
''');
      expect(fc.issues, isEmpty);
      expect(fc.direction, FlowDirection.lr);
      expect(fc.nodes['A']!.label, 'Start');
      expect(fc.nodes['B']!.shape, NodeShape.diamond);
      expect(fc.nodes['C']!.shape, NodeShape.round);
      expect(fc.nodes['D']!.shape, NodeShape.stadium);
      expect(fc.nodes['E']!.shape, NodeShape.cylinder);
      expect(fc.nodes['F']!.shape, NodeShape.circle);
      expect(fc.nodes['G']!.shape, NodeShape.hexagon);
      expect(fc.nodes['H']!.shape, NodeShape.parallelogram);
      expect(fc.nodes['I']!.shape, NodeShape.parallelogramAlt);
      expect(fc.nodes['J']!.shape, NodeShape.asymmetric);
      expect(fc.nodes['K']!.shape, NodeShape.subroutine);
      expect(fc.nodes['L']!.label, 'quoted [x] text');
      expect(fc.nodes['M']!.shape, NodeShape.trapezoid);

      String e(FlowEdge e) => '${e.from}>${e.to}:${e.label ?? ''}:${e.line.name}:${e.head.name}';
      expect(fc.edges.map(e), [
        'A>B::solid:arrow',
        'B>C:Yes:solid:arrow',
        'C>D::solid:arrow',
        'B>E:No:solid:arrow',
        'E>F::dotted:arrow',
        'F>G::thick:arrow',
        'F>H::solid:none',
        'F>I::solid:none',
        'J>K::solid:cross',
        'L>M::solid:circle',
      ]);
    });

    test('ids with dashes, statements with ;, comments and styles', () {
      final fc = parseFlowchart('''
graph TD
  %% comment
  user-service --> db-main; db-main --> cache %% trailing
  classDef hot fill:#f96,stroke:#333
  class cache hot
  style user-service fill:#00ff00
  x:::hot --> y
''');
      expect(fc.issues, isEmpty);
      expect(fc.nodes.keys, containsAll(['user-service', 'db-main', 'cache', 'x', 'y']));
      expect(fc.edges.length, 3);
      expect(fc.nodes['cache']!.style.fill, 0xFFFF9966);
      expect(fc.nodes['x']!.style.stroke, 0xFF333333);
      expect(fc.nodes['user-service']!.style.fill, 0xFF00FF00);
    });

    test('subgraphs, nesting and edges to a subgraph', () {
      final fc = parseFlowchart('''
flowchart TB
  subgraph api [API]
    a1 --> a2
    subgraph inner
      a3
    end
  end
  subgraph Base de datos
    d1
  end
  client --> api
  a2 --> d1
''');
      expect(fc.issues, isEmpty);
      expect(fc.clusters.keys, ['api', 'inner', 'Base de datos']);
      expect(fc.clusters['api']!.title, 'API');
      expect(fc.clusters['inner']!.parent, 'api');
      expect(fc.nodes['a3']!.cluster, 'inner');
      expect(fc.nodes['client']!.cluster, isNull);
      // "client --> api" goes to the subgraph's first node.
      expect(fc.nodes.containsKey('api'), isFalse);
      expect(fc.edges.any((e) => e.from == 'client' && e.to == 'a1'), isTrue);
    });

    test('reports what it does not understand and keeps the rest', () {
      final fc = parseFlowchart('flowchart TD\n  A --> B\n  A -->\n  end\n  C --> D');
      expect(fc.issues.map((i) => i.line), [3, 4]);
      expect(fc.edges.length, 2);
      expect(parseFlowchart('sequenceDiagram\nA-->B').issues, isNotEmpty);
    });
  });

  group('flowchart layout', () {
    test('ranks go down, nodes do not overlap, edges touch their nodes', () {
      final fc = parseFlowchart('''
flowchart TD
  A --> B & C
  B --> D
  C --> D
  D --> A
  A --> D
  D --> D
  subgraph s [Grupo]
    B
    C
  end
''');
      final l = layoutFlowchart(fc, fakeMeasure);
      final r = {for (final n in l.nodes) n.node.id: n.rect};
      expect(r['A']!.center.dy, lessThan(r['B']!.center.dy));
      expect(r['B']!.center.dy, lessThan(r['D']!.center.dy));
      final rects = r.values.toList();
      for (var i = 0; i < rects.length; i++) {
        for (var j = i + 1; j < rects.length; j++) {
          expect(rects[i].overlaps(rects[j]), isFalse, reason: 'overlap $i $j');
        }
        expect(
          Offset.zero & l.size,
          predicate<Rect>((b) => b.contains(rects[i].topLeft) && b.contains(rects[i].bottomRight)),
        );
      }
      // The back edge D --> A is drawn from D to A.
      final back = l.edges.firstWhere((e) => e.edge.from == 'D' && e.edge.to == 'A');
      expect((back.points.first - r['D']!.center).distance, lessThan((back.points.first - r['A']!.center).distance));
      // The cluster wraps B and C.
      final s = l.clusters.single.rect;
      expect(s.contains(r['B']!.center) && s.contains(r['C']!.center), isTrue);
      expect(s.contains(r['A']!.center), isFalse);
    });

    test('LR places ranks left to right and labels get room', () {
      final fc = parseFlowchart('flowchart LR\n  A -->|un texto largo| B --> C');
      final l = layoutFlowchart(fc, fakeMeasure);
      final r = {for (final n in l.nodes) n.node.id: n.rect};
      expect(r['A']!.right, lessThan(r['B']!.left));
      expect(r['B']!.right, lessThan(r['C']!.left));
      final label = l.edges.first.labelRect!;
      expect(label.left, greaterThanOrEqualTo(r['A']!.right));
      expect(label.right, lessThanOrEqualTo(r['B']!.left));
    });

    test('a big graph lays out quickly', () {
      final b = StringBuffer('flowchart TD\n');
      for (var i = 0; i < 120; i++) {
        b.writeln('  n$i --> n${(i * 7 + 3) % 120}');
        b.writeln('  n$i --> n${i + 1}');
      }
      final sw = Stopwatch()..start();
      final l = layoutFlowchart(parseFlowchart(b.toString()), fakeMeasure);
      expect(l.nodes.length, 121);
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });
  });

  group('sequence', () {
    const src = '''
sequenceDiagram
  autonumber
  participant C as Cliente
  actor U as Usuario
  C->>+API: POST /login
  API->>DB: SELECT
  DB-->>API: fila
  Note over API,DB: transacción
  alt ok
    API-->>C: 200
  else error
    API--xC: 401
  end
  loop cada 5s
    C-)C: poll
  end
  API-->>-C: fin
  Note right of DB: nota
''';

    test('parser', () {
      final sd = parseSequence(src);
      expect(sd.issues, isEmpty);
      expect(sd.autonumber, isTrue);
      expect(sd.participants.map((p) => p.id), ['C', 'U', 'API', 'DB']);
      expect(sd.participants[0].label, 'Cliente');
      expect(sd.participants[1].actor, isTrue);
      final msgs = sd.events.whereType<SeqMessage>().toList();
      expect(msgs.length, 7);
      expect(msgs[0].activate, isTrue);
      expect(msgs[2].style, SeqLine.dotted);
      expect(msgs[4].head, SeqHead.cross);
      expect(msgs[5].head, SeqHead.open);
      expect(msgs[6].deactivate, isTrue);
      expect(sd.events.whereType<SeqBlockStart>().map((b) => b.kind), ['alt', 'loop']);
      expect(sd.events.whereType<SeqBlockElse>().single.label, 'error');
      expect(sd.events.whereType<SeqNote>().first.actors, ['API', 'DB']);
    });

    test('parser errors', () {
      final sd = parseSequence('sequenceDiagram\n  A->>B: ok\n  esto no\n  end\n  else x');
      expect(sd.issues.map((i) => i.line), [3, 4, 5]);
      expect(sd.events.length, 1);
    });

    test('layout', () {
      final sd = parseSequence(src);
      final l = layoutSequence(sd, fakeMeasure);
      final xs = l.participants.map((p) => p.x).toList();
      for (var i = 1; i < xs.length; i++) {
        expect(xs[i], greaterThan(xs[i - 1]));
      }
      // Messages go down in order and their labels fit between the columns.
      final ys = l.messages.map((m) => m.start.dy).toList();
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]));
      }
      expect(l.messages.where((m) => m.selfLoop).length, 1);
      expect(l.activations, isNotEmpty);
      final alt = l.blocks.firstWhere((b) => b.start.kind == 'alt');
      expect(alt.sections.length, 1);
      for (final m in l.messages) {
        expect(m.labelRect.left, greaterThanOrEqualTo(0));
        expect(m.labelRect.right, lessThanOrEqualTo(l.size.width));
      }
      for (final p in l.participants) {
        expect(p.top.left, greaterThanOrEqualTo(0));
      }
    });
  });

  test('diagrams are saved with the review and merged with external changes', () {
    final now = DateTime(2026);
    ReviewDiagram d(String id, String title, String src, [DateTime? at]) =>
        ReviewDiagram(id: id, title: title, source: src, createdAt: now, updatedAt: at ?? now);
    final r = Review(id: 'r', title: 'R', createdAt: now, updatedAt: now, diagrams: [d('a', 'A', 'flowchart TD')]);
    final back = Review.fromJson(r.toJson());
    expect(back.diagrams.single.title, 'A');
    expect(back.diagrams.single.kind, DiagramKind.flowchart);
    expect(Review(id: 'x', title: 'x', createdAt: now, updatedAt: now).toJson().containsKey('diagrams'), isFalse);

    final base = ReviewSnapshot.of(r);
    final local = Review.fromJson(r.toJson())..diagrams.add(d('b', 'B', 'sequenceDiagram'));
    final remote = Review.fromJson(r.toJson());
    remote.diagrams[0] = d('a', 'A2', 'flowchart LR', now.add(const Duration(seconds: 1)));
    remote.diagrams.add(d('c', 'C', 'graph TD'));
    mergeReviewInto(local, base, remote);
    expect(local.diagrams.map((x) => '${x.id}:${x.title}'), ['a:A2', 'c:C', 'b:B']);
  });

  // Same inputs as "mermaid checks match the app parsers" in mcp/test/ops.test.ts:
  // the MCP server validates diagrams with a port of these parsers.
  test('parity with the MCP validator', () {
    final fc = parseFlowchart(
      [
        'flowchart LR',
        '  A[Start] --> B{Is it?}',
        '  B -->|Yes| C(Round) --> D([Stadium])',
        '  B -- No --> E[(DB)]',
        '  E -.-> F((Circle)) ==> G{{Hex}}',
        r'  F --- H[/In/] & I[\Out\]',
        '  J>Flag] --x K[[Sub]]',
        r'  L["quoted [x] text"] --o M[/trap\]',
        '  user-service --> db-main; db-main --> cache %% trailing',
        '  subgraph api [API]',
        '    x:::hot --> y',
        '  end',
        '  classDef hot fill:#f96',
      ].join('\n'),
    );
    expect(fc.issues, isEmpty);
    expect((fc.nodes.length, fc.edges.length, fc.clusters.length), (18, 13, 1));

    final sd = parseSequence(
      [
        'sequenceDiagram',
        '  autonumber',
        '  participant C as Cliente',
        '  actor U as Usuario',
        '  C->>+API: POST /login',
        '  DB-->>API: fila',
        '  Note over API,DB: transacción',
        '  alt ok',
        '    API--xC: 401',
        '  else error',
        '    C-)C: poll',
        '  end',
        '  API-->>-C: fin',
      ].join('\n'),
    );
    expect(sd.issues, isEmpty);
    expect(
      (sd.participants.length, sd.events.whereType<SeqMessage>().length, sd.events.whereType<SeqNote>().length),
      (4, 5, 1),
    );
  });

  test('css colors', () {
    expect(parseCssColor('#abc'), 0xFFAABBCC);
    expect(parseCssColor('rgb(255, 0, 0)'), 0xFFFF0000);
    expect(parseCssColor('rgba(0,0,255,0.5)'), 0x800000FF);
    expect(parseCssColor('nope'), isNull);
  });
}
