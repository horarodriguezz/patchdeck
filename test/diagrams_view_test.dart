import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patchdeck/app.dart';
import 'package:patchdeck/app_scope.dart';
import 'package:patchdeck/models/app_settings.dart';
import 'package:patchdeck/models/diagram.dart';
import 'package:patchdeck/models/review.dart';
import 'package:patchdeck/services/app_paths.dart';
import 'package:patchdeck/services/review_repository.dart';
import 'package:patchdeck/services/settings_repository.dart';
import 'package:patchdeck/state/reviews_controller.dart';
import 'package:patchdeck/state/settings_controller.dart';
import 'package:patchdeck/state/shell_controller.dart';
import 'package:patchdeck/state/workspace_controller.dart';
import 'package:patchdeck/ui/diagrams/diagram_painters.dart';
import 'package:patchdeck/ui/diagrams/diagram_viewport.dart';
import 'package:patchdeck/ui/diagrams/diagrams_view.dart';
import 'package:patchdeck/ui/diff/diff_rows.dart';
import 'package:patchdeck/ui/diff/diff_view.dart';
import 'package:patchdeck/ui/workspace/left_panel.dart';

final _raw = File('test/fixtures/sample.patch').readAsStringSync();

Future<(ReviewRepository, WorkspaceController)> _pump(WidgetTester tester, {List<ReviewDiagram>? diagrams}) async {
  tester.view.physicalSize = const Size(1400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final onError = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    onError?.call(d);
  };
  addTearDown(() => FlutterError.onError = onError);
  final tmp = Directory.systemTemp.createTempSync('patchdeck_diagrams');
  final paths = AppPaths(configDir: Directory('${tmp.path}/c'), dataDir: Directory('${tmp.path}/d'));
  final repo = ReviewRepository(paths);
  await tester.runAsync(
    () => repo.save(
      Review(
        id: 'r1',
        title: 'Review',
        createdAt: DateTime(2024),
        updatedAt: DateTime(2024),
        patches: [PatchEntry(id: 'p1', name: 'A', raw: _raw, createdAt: DateTime(2024))],
        diagrams: diagrams,
      ),
    ),
  );
  final reviews = ReviewsController(repo);
  await tester.runAsync(reviews.refresh);
  final shell = ShellController()..openReview('r1');
  await tester.pumpWidget(
    AppScope(
      settings: SettingsController(SettingsRepository(paths), AppSettings.defaults()),
      reviews: reviews,
      reviewRepo: repo,
      shell: shell,
      child: const PatchdeckApp(),
    ),
  );
  for (var i = 0; i < 50 && find.byType(FileHeaderRow).evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  return (repo, tester.widget<DiffView>(find.byType(DiffView)).workspace);
}

void main() {
  testWidgets('the diagrams view covers only the diff, keeps context and notes usable and saves', (tester) async {
    final (repo, ws) = await _pump(tester);

    await tester.tap(find.byTooltip('Diagramas de flujo y de secuencia (Ctrl+D)'));
    await tester.pumpAndSettle();
    final view = find.byType(DiagramsView);
    expect(view, findsOneWidget);
    expect(find.text('Esta review no tiene diagramas'), findsOneWidget);

    // Over the diff only: the left panel and the notes stay beside it.
    final viewRect = tester.getRect(view);
    expect(viewRect.left, greaterThanOrEqualTo(tester.getRect(find.byType(LeftPanel)).right));
    expect(viewRect.right, lessThanOrEqualTo(tester.getRect(find.text('Notas').first).left));
    // What is underneath stays mounted.
    expect(find.byType(DiffView), findsOneWidget);

    // New flowchart: opens the code editor and draws it.
    await tester.tap(find.text('Diagrama de flujo'));
    await tester.pumpAndSettle();
    expect(ws.diagrams.single.kind, DiagramKind.flowchart);
    expect(find.byType(DiagramViewport), findsOneWidget);
    expect(find.descendant(of: view, matching: find.byType(CustomPaint)), findsWidgets);
    expect(find.text('Ocultar código'), findsOneWidget);

    // Typing redraws it; a broken line is reported.
    final editor = find.descendant(of: view, matching: find.byType(TextField));
    await tester.enterText(editor, 'flowchart LR\n  A --> B\n  ???');
    await tester.pump(); // rebuild with the new source: the relayout timer starts
    await tester.pump(DiagramViewport.relayoutDelay);
    expect(find.text('1 problema en el código'), findsOneWidget);
    await tester.enterText(editor, 'flowchart LR\n  A --> B');
    await tester.pump(); // rebuild with the new source: the relayout timer starts
    await tester.pump(DiagramViewport.relayoutDelay);
    expect(find.text('1 problema en el código'), findsNothing);
    expect(ws.diagrams.single.source, 'flowchart LR\n  A --> B');

    // The notes are still editable while the view is open.
    final notes = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == 'Tus anotaciones libres (Markdown)',
    );
    if (notes.evaluate().isEmpty) {
      await tester.tap(find.text('Editar').last);
      await tester.pumpAndSettle();
    }
    await tester.enterText(notes, 'nota mientras miro el diagrama');
    expect(ws.review.notesMarkdown, 'nota mientras miro el diagrama');

    // Esc closes it, Ctrl+D opens it again with the same diagram.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(view, findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(view, findsOneWidget);
    expect(find.text('Flujo 1'), findsOneWidget);

    // The left panel stays usable: open "Archivos" and jump to a file, which
    // closes the diagrams to show it in the diff.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(view, findsOneWidget);
    final fileInTree = find.descendant(of: find.byType(LeftPanel), matching: find.text('greet.ts'));
    expect(fileInTree, findsOneWidget);
    await tester.tap(fileInTree);
    await tester.pumpAndSettle();
    expect(view, findsNothing);
    expect(ws.diagramsOpen, isFalse);
    ws.openDiagrams();
    await tester.pumpAndSettle();

    // What gets written to disk.
    await tester.runAsync(() => repo.save(ws.review));
    final saved = await tester.runAsync(() => repo.load('r1'));
    expect(saved!.diagrams.single.source, 'flowchart LR\n  A --> B');
    expect(saved.diagrams.single.title, 'Flujo 1');
  });

  testWidgets('diagrams of several kinds, selection by tab', (tester) async {
    final now = DateTime(2024);
    final (_, ws) = await _pump(
      tester,
      diagrams: [
        ReviewDiagram(id: 'd1', title: 'Capas', source: flowchartTemplate, createdAt: now, updatedAt: now),
        ReviewDiagram(id: 'd2', title: 'Login', source: sequenceTemplate, createdAt: now, updatedAt: now),
      ],
    );
    ws.openDiagrams();
    await tester.pumpAndSettle();
    expect(ws.selectedDiagram!.id, 'd1');
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is FlowchartPainter), findsOneWidget);
    await tester.tap(find.text('Login'));
    await tester.pumpAndSettle();
    expect(ws.selectedDiagram!.id, 'd2');
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is SequencePainter), findsOneWidget);
    // Hidden code by default: only the drawing.
    expect(find.descendant(of: find.byType(DiagramsView), matching: find.byType(TextField)), findsNothing);
  });

  group('viewport performance', () {
    Future<RenderCustomPaint> pumpViewport(WidgetTester tester, String source) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DiagramViewport(source: source, fitSignal: 0)),
        ),
      );
      await tester.pumpAndSettle();
      return tester.renderObject<RenderCustomPaint>(
        find.byWidgetPredicate((w) => w is CustomPaint && (w.painter is FlowchartPainter || w.painter is SequencePainter)),
      );
    }

    testWidgets('panning and zooming move the painted layer without repainting the diagram', (tester) async {
      final ro = await pumpViewport(tester, flowchartTemplate);
      final painter = ro.painter;
      final drag = await tester.startGesture(tester.getCenter(find.byType(InteractiveViewer)));
      for (var i = 0; i < 10; i++) {
        await drag.moveBy(const Offset(6, 4));
        await tester.pump(const Duration(milliseconds: 16));
        expect(ro.painter, same(painter), reason: 'frame $i of the drag');
        expect(ro.debugNeedsPaint, isFalse);
      }
      await drag.up();
      final before = find.textContaining('%').evaluate().map((e) => (e.widget as Text).data).single;
      await tester.tap(find.byTooltip('Acercar'));
      await tester.pump();
      expect(ro.painter, same(painter));
      // The zoom percentage does follow the transform.
      expect(find.textContaining('%').evaluate().map((e) => (e.widget as Text).data).single, isNot(before));
    });

    testWidgets('a changing source is laid out once it settles, keeping the last drawing meanwhile', (tester) async {
      Widget viewport(String source) => MaterialApp(
        home: Scaffold(body: DiagramViewport(source: source, fitSignal: 0)),
      );
      final ro = await pumpViewport(tester, 'flowchart TD\n  A --> B');
      final first = ro.painter;
      // Several quick changes: nothing is laid out yet.
      for (final src in ['flowchart TD\n  A --> B --> C', 'flowchart TD\n  A --> B --> C --> D']) {
        await tester.pumpWidget(viewport(src));
        await tester.pump(const Duration(milliseconds: 50));
        expect(ro.painter, same(first));
      }
      await tester.pump(DiagramViewport.relayoutDelay);
      await tester.pump();
      final settled = ro.painter as FlowchartPainter;
      expect(settled, isNot(same(first)));
      expect(settled.layout.nodes.length, 4);
    });
  });
}
