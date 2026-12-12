import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patchdeck/app.dart';
import 'package:patchdeck/app_scope.dart';
import 'package:patchdeck/models/app_settings.dart';
import 'package:patchdeck/models/review.dart';
import 'package:patchdeck/services/app_paths.dart';
import 'package:patchdeck/services/review_repository.dart';
import 'package:patchdeck/services/settings_repository.dart';
import 'package:patchdeck/state/reviews_controller.dart';
import 'package:patchdeck/state/scroll_memory.dart';
import 'package:patchdeck/state/settings_controller.dart';
import 'package:patchdeck/state/shell_controller.dart';
import 'package:patchdeck/state/view_history.dart';
import 'package:patchdeck/state/workspace_controller.dart';
import 'package:patchdeck/ui/diagrams/diagrams_view.dart';
import 'package:patchdeck/ui/diff/diff_pane.dart';
import 'package:patchdeck/ui/finalize/finalize_screen.dart';
import 'package:patchdeck/ui/references/references_panel.dart';
import 'package:patchdeck/ui/workspace/file_view.dart';
import 'package:patchdeck/ui/workspace/folder_tab.dart';

/// Closing a view goes back to the one that was showing before it, and
/// every view comes back with the scroll it was left at.

/// One new file of [n] lines: long enough to scroll.
String _bigPatch(int n) => [
  'diff --git a/big.ts b/big.ts',
  'new file mode 100644',
  '--- /dev/null',
  '+++ b/big.ts',
  '@@ -0,0 +1,$n @@',
  for (var i = 1; i <= n; i++) '+const line$i = $i;',
  '',
].join('\n');

Directory _tempDir(String name) {
  final d = Directory.systemTemp.createTempSync(name);
  addTearDown(() => d.deleteSync(recursive: true));
  return d;
}

void main() {
  group('ViewHistory', () {
    test('back goes to the view under the current one, down to the root', () {
      final h = ViewHistory<WorkspacePage>(const DiffPage());
      expect(h.current, isA<DiffPage>());
      expect(h.back(), isFalse);
      h.open(const FilePage('a'));
      h.open(const DiagramsPage());
      h.open(const ReferencesPage('c1'));
      expect(h.current, isA<ReferencesPage>());
      expect(h.back(), isTrue);
      expect(h.current, isA<DiagramsPage>());
      h.back();
      expect((h.current as FilePage).path, 'a');
      h.back();
      expect(h.current, isA<DiffPage>());
    });

    test('one view of each kind: opening it again moves it to the top', () {
      final h = ViewHistory<WorkspacePage>(const DiffPage())
        ..open(const FilePage('a'))
        ..open(const DiagramsPage())
        ..open(const FilePage('b'));
      expect(h.opened.length, 2);
      expect((h.current as FilePage).path, 'b');
      h.back();
      expect(h.current, isA<DiagramsPage>());
      h.back();
      expect(h.isAtRoot, isTrue);
    });

    test('opening the root clears it; removeWhere drops views anywhere', () {
      final h = ViewHistory<WorkspacePage>(const DiffPage())
        ..open(const FilePage('a'))
        ..open(const DiagramsPage());
      expect(h.removeWhere((v) => v is FilePage), isTrue);
      expect(h.removeWhere((v) => v is FilePage), isFalse);
      expect(h.current, isA<DiagramsPage>());
      h.back();
      expect(h.isAtRoot, isTrue);
      h
        ..open(const FilePage('a'))
        ..open(const DiffPage());
      expect(h.isAtRoot, isTrue);
    });
  });

  test('ScrollMemory keeps the most recent keys', () {
    final m = ScrollMemory(capacity: 2)
      ..save('a', 1)
      ..save('b', 2)
      ..save('a', 3)
      ..save('c', 4);
    expect(m.offset('a'), 3);
    expect(m.offset('b'), 0, reason: 'the least recently saved key is dropped');
    expect(m.offset('c'), 4);
  });

  testWidgets('closing a view goes back to the previous one, at the scroll it was left', (tester) async {
    tester.view.physicalSize = const Size(1440, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('overflowed')) return;
      onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);

    final root = _tempDir('patchdeck_nav_root');
    File('${root.path}/long.ts').writeAsStringSync([for (var i = 0; i < 300; i++) 'const v$i = $i;'].join('\n'));

    final tmp = _tempDir('patchdeck_nav');
    final paths = AppPaths(configDir: Directory('${tmp.path}/c'), dataDir: Directory('${tmp.path}/d'));
    final repo = ReviewRepository(paths);
    final review = Review(
      id: 'r1',
      title: 'Review',
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
      patches: [PatchEntry(id: 'p1', name: 'A', raw: _bigPatch(200), createdAt: DateTime(2024))],
      comments: [
        ReviewComment(
          id: 'c1',
          anchors: [for (var i = 1; i <= 120; i++) LineAnchor(patchId: 'p1', path: 'big.ts', newLine: i)],
          labelIds: const [],
          text: 'Muchas líneas',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        ),
      ],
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

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    Future<void> esc() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle();
    }

    /// The vertical scroll of the list inside [of].
    ScrollPosition vertical(Finder of) => tester
        .stateList<ScrollableState>(find.descendant(of: of, matching: find.byType(Scrollable)))
        .map((s) => s.position)
        .firstWhere((p) => p.axis == Axis.vertical && p.maxScrollExtent > 0);

    for (var i = 0; i < 50 && find.byType(DiffPane).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await settle();
    final ws = tester.widget<DiffPane>(find.byType(DiffPane)).workspace;

    // The diff, scrolled.
    vertical(find.byType(DiffPane)).jumpTo(900);
    await tester.pump();

    // A file of the folder replaces the diff (unmounting it); scroll it.
    ws.openLeftTab(WorkspaceController.tabFiles);
    await settle();
    ws.setFolder(root.path);
    await settle();
    await tester.tap(find.descendant(of: find.byType(FolderTab), matching: find.text('long.ts')));
    await settle();
    expect(find.byType(FileView), findsOneWidget);
    expect(find.byType(DiffPane), findsNothing);
    vertical(find.byType(FileView)).jumpTo(1200);
    await tester.pump();

    // Diagrams over it; Esc → back to the file (not the diff), same scroll.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle();
    expect(find.byType(DiagramsView), findsOneWidget);
    expect(find.byType(FileView), findsNothing);
    await esc();
    expect(find.byType(DiagramsView), findsNothing);
    expect(find.byType(FileView), findsOneWidget);
    expect(vertical(find.byType(FileView)).pixels, 1200);

    // The references of a comment over the file: scroll, then the
    // "Finalizar review" screen over them; back, back.
    ws.openReferences('c1');
    await settle();
    expect(find.byType(ReferencesPanel), findsOneWidget);
    vertical(find.byType(ReferencesPanel)).jumpTo(300);
    await tester.pump();
    await tester.tap(find.text('Finalizar review'));
    await settle();
    expect(find.byType(FinalizeScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Volver al workspace'));
    await settle();
    expect(find.byType(ReferencesPanel), findsOneWidget);
    expect(vertical(find.byType(ReferencesPanel)).pixels, 300);
    await esc();
    expect(find.byType(FileView), findsOneWidget);
    expect(vertical(find.byType(FileView)).pixels, 1200);

    // The cross of the file: back to the diff, where it was left.
    await tester.tap(find.byTooltip('Cerrar (Esc)'));
    await settle();
    expect(find.byType(FileView), findsNothing);
    expect(vertical(find.byType(DiffPane)).pixels, 900);
    expect(ws.page, isA<DiffPage>());

    // Opening the same file again comes back where it was too.
    await tester.tap(find.descendant(of: find.byType(FolderTab), matching: find.text('long.ts')));
    await settle();
    expect(vertical(find.byType(FileView)).pixels, 1200);

    // Closing the folder drops its file from the history.
    ws.openDiagrams();
    await settle();
    ws.setFolder(null);
    await settle();
    await esc();
    expect(ws.page, isA<DiffPage>());
    expect(find.byType(DiffPane), findsOneWidget);

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });
}
