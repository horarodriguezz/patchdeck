import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patchdeck/app.dart';
import 'package:patchdeck/app_scope.dart';
import 'package:patchdeck/diff/diff_parser.dart';
import 'package:patchdeck/models/app_settings.dart';
import 'package:patchdeck/models/review.dart';
import 'package:patchdeck/services/app_paths.dart';
import 'package:patchdeck/services/review_repository.dart';
import 'package:patchdeck/services/settings_repository.dart';
import 'package:patchdeck/state/patch_model.dart';
import 'package:patchdeck/state/reviews_controller.dart';
import 'package:patchdeck/state/settings_controller.dart';
import 'package:patchdeck/state/shell_controller.dart';
import 'package:patchdeck/theme/app_themes.dart';
import 'package:patchdeck/theme/theme_builder.dart';
import 'package:patchdeck/ui/comments/comment_card.dart';
import 'package:patchdeck/ui/diff/comment_composer.dart';
import 'package:patchdeck/ui/diff/diff_rows.dart';
import 'package:patchdeck/ui/diff/diff_view.dart';
import 'package:patchdeck/ui/diff/line_cell.dart';
import 'package:patchdeck/ui/diff/static_code_line.dart';
import 'package:patchdeck/ui/finalize/code_snippet.dart';
import 'package:patchdeck/ui/references/references_panel.dart';

final _raw = File('test/fixtures/sample.patch').readAsStringSync();

LineAnchor _greet(int n) => LineAnchor(patchId: 'p1', path: 'src/greet.ts', newLine: n);

/// Lines 2-3 and 6 of greet.ts (two runs), line 11 of app.css and one
/// anchor that no longer exists.
final _comment = ReviewComment(
  id: 'c1',
  anchors: [
    _greet(2),
    _greet(3),
    // Context line: old 4 / new 6.
    const LineAnchor(patchId: 'p1', path: 'src/greet.ts', oldLine: 4, newLine: 6),
    const LineAnchor(patchId: 'p1', path: 'styles/app.css', newLine: 11),
    const LineAnchor(patchId: 'p1', path: 'nope.ts', newLine: 1),
  ],
  labelIds: const [],
  text: 'Revisar estas líneas',
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

Future<ShellController> _pumpWorkspace(WidgetTester tester) async {
  // Short window so the fixture patch scrolls.
  tester.view.physicalSize = const Size(1200, 560);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // The test font (Ahem) is wider than real fonts: ignore overflow stripes.
  final onError = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    onError?.call(d);
  };
  addTearDown(() => FlutterError.onError = onError);
  final tmp = Directory.systemTemp.createTempSync('patchdeck_refs');
  final paths = AppPaths(configDir: Directory('${tmp.path}/c'), dataDir: Directory('${tmp.path}/d'));
  final repo = ReviewRepository(paths);
  final review = Review(
    id: 'r1',
    title: 'Review',
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
    patches: [PatchEntry(id: 'p1', name: 'A', raw: _raw, createdAt: DateTime(2024))],
    comments: [_comment],
  );
  await tester.runAsync(() => repo.save(review));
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
  return shell;
}

Future<void> _ctrlTap(WidgetTester tester, Finder f) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.tap(f);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Future<void> _doubleTap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pump(const Duration(milliseconds: 60));
  await tester.tap(f);
  await tester.pump();
}

void main() {
  testWidgets('Ctrl+click opens the references over the diff; the cross and Esc leave it where it was', (tester) async {
    final shell = await _pumpWorkspace(tester);
    final view = tester.widget<DiffView>(find.byType(DiffView));
    final ws = view.workspace;
    final scroll = view.controller;

    // Scroll down to the comment card and remember where the diff is.
    scroll.jumpTo(math.min(120.0, scroll.position.maxScrollExtent));
    await tester.pumpAndSettle();
    final offset = scroll.offset;
    expect(offset, greaterThan(0));
    final card = find.byType(CommentRow);
    expect(card, findsOneWidget);

    await _ctrlTap(tester, card);
    final panel = find.byType(ReferencesPanel);
    expect(panel, findsOneWidget);
    expect(find.byType(CommentComposer), findsNothing, reason: 'Ctrl+click does not edit');
    // Only the referenced lines, one header per file, "⋯" between runs.
    expect(find.descendant(of: panel, matching: find.byType(StaticCodeLine)), findsNWidgets(4));
    expect(find.descendant(of: panel, matching: find.byType(FileHeaderBar)), findsNWidgets(2));
    expect(find.descendant(of: panel, matching: find.text('⋯')), findsOneWidget);
    expect(find.descendant(of: panel, matching: find.text('Revisar estas líneas')), findsOneWidget);
    expect(find.text('1 referencia ya no se encuentra en los patches'), findsOneWidget);
    // The diff is still mounted underneath, untouched.
    expect(find.byType(DiffView), findsOneWidget);
    expect(scroll.offset, offset);

    await tester.tap(find.byTooltip('Cerrar (Esc)'));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(tester.widget<DiffView>(find.byType(DiffView)).controller, same(scroll));
    expect(scroll.offset, offset);

    ws.openReferences('c1');
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(scroll.offset, offset);

    // A plain click still edits.
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(CommentComposer), findsOneWidget);

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });

  testWidgets('double click on a reference jumps to the line in the diff and highlights it', (tester) async {
    final shell = await _pumpWorkspace(tester);
    final ws = tester.widget<DiffView>(find.byType(DiffView)).workspace;

    // From the comments tab, also with Ctrl+click.
    ws.openLeftTab(1);
    await tester.pumpAndSettle();
    await _ctrlTap(tester, find.byType(CommentCard));
    final panel = find.byType(ReferencesPanel);
    expect(panel, findsOneWidget);

    // The app.css line (the last reference).
    final line = find.descendant(of: panel, matching: find.byType(StaticCodeLine)).last;
    final target = tester.widget<StaticCodeLine>(line).line;
    await _doubleTap(tester, line);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(panel, findsNothing);
    expect(ws.flashKey, isNotNull);
    expect(ws.model('p1')!.lineFor(ws.flashKey!), same(target));
    final flash = find.byType(LineFlash);
    expect(flash, findsOneWidget);
    expect(
      find.descendant(of: flash, matching: find.byWidgetPredicate((w) => w is LineCell && identical(w.line, target))),
      findsOneWidget,
    );
    // The highlight fades and goes away.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(ws.flashKey, isNull);
    expect(find.byType(LineFlash), findsNothing);

    // Navigating from the comments tab closes the panel too.
    ws.openReferences('c1');
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    await tester.tap(find.byType(CommentCard));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });

  testWidgets('the finalization snippet shows every line of the comment', (tester) async {
    final parsed = parsePatch(_raw);
    final model = PatchModel(PatchEntry(id: 'p1', name: 'A', raw: _raw, createdAt: DateTime(2024)), parsed);
    // Every line of greet.ts (well over the old cap of 8) plus app.css.
    final keys = [
      for (final f in [0, 1])
        for (var h = 0; h < parsed.files[f].hunks.length; h++)
          for (var i = 0; i < parsed.files[f].hunks[h].lines.length; i++) ('p1', f, h, i),
    ];
    expect(keys.length, greaterThan(12));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildThemeData(themeSpecById(AppSettings.defaults().themeId)),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CodeSnippet(model: model, keys: keys),
          ),
        ),
      ),
    );
    expect(find.byType(StaticCodeLine), findsNWidgets(keys.length));
    expect(find.textContaining('líneas más'), findsNothing);
  });
}
