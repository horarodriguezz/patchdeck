import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patchdeck/app.dart';
import 'package:patchdeck/app_scope.dart';
import 'package:patchdeck/diff/diff_models.dart';
import 'package:patchdeck/diff/diff_parser.dart';
import 'package:patchdeck/models/app_settings.dart';
import 'package:patchdeck/models/review.dart';
import 'package:patchdeck/services/app_paths.dart';
import 'package:patchdeck/services/review_repository.dart';
import 'package:patchdeck/services/settings_repository.dart';
import 'package:patchdeck/state/diff_search.dart';
import 'package:patchdeck/state/reviews_controller.dart';
import 'package:patchdeck/state/settings_controller.dart';
import 'package:patchdeck/state/shell_controller.dart';
import 'package:patchdeck/state/workspace_controller.dart';
import 'package:patchdeck/diff/diff_layout.dart';
import 'package:patchdeck/ui/comments/comment_card.dart';
import 'package:patchdeck/ui/common/quick_picker.dart';
import 'package:patchdeck/ui/diff/code_text.dart';
import 'package:patchdeck/ui/diff/comment_composer.dart';
import 'package:patchdeck/ui/diff/diff_rows.dart';
import 'package:patchdeck/ui/diff/diff_view.dart';
import 'package:patchdeck/ui/workspace/files_tab.dart';
import 'package:patchdeck/ui/workspace/search_bar.dart';

final _raw = File('test/fixtures/sample.patch').readAsStringSync();

Future<WorkspaceController> _workspace(ReviewRepository repo, Review r) async {
  final ws = WorkspaceController(repo: repo, review: r, highlight: false);
  for (var i = 0; i < 200 && ws.model(r.patches.first.id) == null; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return ws;
}

Review _review({List<ReviewComment>? comments}) => Review(
  id: 'r1',
  title: 'Review',
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
  patches: [PatchEntry(id: 'p1', name: 'A', raw: _raw, createdAt: DateTime(2024))],
  comments: comments,
);

Future<ShellController> _pumpWorkspace(WidgetTester tester, Size size, {List<ReviewComment>? comments}) async {
  // Short window so the small fixture patch scrolls.
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // The test font (Ahem) is wider than real fonts: ignore overflow stripes.
  final onError = FlutterError.onError;
  FlutterError.onError = (d) {
    if (d.exceptionAsString().contains('overflowed')) return;
    onError?.call(d);
  };
  addTearDown(() => FlutterError.onError = onError);
  final tmp = Directory.systemTemp.createTempSync('patchdeck_ws');
  final paths = AppPaths(configDir: Directory('${tmp.path}/c'), dataDir: Directory('${tmp.path}/d'));
  final repo = ReviewRepository(paths);
  await tester.runAsync(() => repo.save(_review(comments: comments)));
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
  // Load + parse happen off the fake clock.
  for (var i = 0; i < 50 && find.byType(FileHeaderRow).evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }
  return shell;
}

void main() {
  test('viewed files persist, collapse, and survive a reload', () async {
    final dir = await Directory.systemTemp.createTemp('patchdeck_viewed');
    final repo = ReviewRepository(AppPaths(configDir: dir, dataDir: dir));
    final ws = await _workspace(repo, _review());
    expect(ws.viewedCount('p1'), 0);
    ws.setViewed('p1', 0, true);
    expect(ws.isViewed('p1', 0), isTrue);
    expect(ws.collapsedFiles('p1'), contains(0));
    expect(ws.viewedCount('p1'), 1);
    await ws.flush();

    final again = Review.fromJson(ws.review.toJson());
    final ws2 = await _workspace(repo, again);
    expect(ws2.isViewed('p1', 0), isTrue);
    expect(ws2.collapsedFiles('p1'), contains(0), reason: 'viewed files start collapsed');

    ws2.setViewed('p1', 0, false);
    expect(ws2.collapsedFiles('p1'), isNot(contains(0)));
    ws2.removePatch('p1');
    expect(ws2.review.viewedFiles, isEmpty);
    ws.dispose();
    ws2.dispose();
  });

  test('search finds matches in order and wraps around', () async {
    final dir = await Directory.systemTemp.createTemp('patchdeck_search');
    final repo = ReviewRepository(AppPaths(configDir: dir, dataDir: dir));
    final ws = await _workspace(repo, _review());
    final s = DiffSearchController()..show();
    s.setQuery(ws, 'e');
    expect(s.matches, isNotEmpty);
    for (var i = 1; i < s.matches.length; i++) {
      final a = s.matches[i - 1], b = s.matches[i];
      final ka = a.key, kb = b.key;
      final cmp = [ka.$2 - kb.$2, ka.$3 - kb.$3, ka.$4 - kb.$4, a.start - b.start].firstWhere((d) => d != 0);
      expect(cmp, lessThan(0));
    }
    expect(s.step(1), same(s.matches.first));
    expect(s.step(-1), same(s.matches.last));
    expect(s.marksFor(s.matches.last.key)!.any((m) => m.current), isTrue);

    final upper = s.matches.length;
    s.setCaseSensitive(ws, true);
    s.setQuery(ws, 'E');
    expect(s.matches.length, lessThan(upper));
    s.hide();
    expect(s.marksFor(s.matches.isEmpty ? ('p1', 0, 0, 0) : s.matches.first.key), isNull);
    ws.dispose();
  });

  test('code span splits syntax segments at match boundaries', () {
    const line = DiffLine(LineKind.add, null, 1, 'const foo = foo;');
    final span = buildCodeSpan(
      line,
      const TextStyle(),
      const [],
      marks: const [(start: 6, end: 9, current: false), (start: 12, end: 15, current: true)],
    );
    final parts = [for (final c in span.children!) (c as TextSpan).text];
    expect(parts.join(), 'const foo = foo;');
    expect(parts, ['const ', 'foo', ' = ', 'foo', ';']);
    final current = span.children![3] as TextSpan;
    expect(current.style!.backgroundColor, isNotNull);
  });

  testWidgets('macOS: the shortcuts use ⌘ (Ctrl does nothing) and the tooltips say so', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await _pumpWorkspace(tester, const Size(1440, 480));

      Future<void> press(LogicalKeyboardKey mod, LogicalKeyboardKey k) async {
        await tester.sendKeyDownEvent(mod);
        await tester.sendKeyEvent(k);
        await tester.sendKeyUpEvent(mod);
        await tester.pumpAndSettle();
      }

      expect(find.byTooltip('Ocultar notas (⌘R)'), findsOneWidget);
      expect(find.byTooltip('Buscar (⌘F)'), findsOneWidget);
      await press(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyR);
      expect(find.byTooltip('Ocultar notas (⌘R)'), findsOneWidget, reason: 'Ctrl+R is not a shortcut on macOS');
      await press(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyR);
      expect(find.byTooltip('Mostrar notas (⌘R)'), findsOneWidget);
      await press(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyL);
      expect(find.byTooltip('Ocultar panel izquierdo (⌘L)'), findsOneWidget);

      // ⌘F opens the search; ⌘G / ⇧⌘G step through the matches.
      await press(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyF);
      expect(find.text('Buscar en los patches visibles'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'return');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^1 de \d+$')), findsOneWidget);
      await press(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyG);
      expect(find.textContaining(RegExp(r'^2 de \d+$')), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.keyG);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(find.textContaining(RegExp(r'^1 de \d+$')), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets(
    'Ctrl+F searches, Ctrl+L / Ctrl+R / Ctrl+G / Ctrl+E toggle panels, headers stick and can be marked viewed',
    (tester) async {
      final shell = await _pumpWorkspace(tester, const Size(1440, 480));
      expect(find.byType(FileHeaderRow), findsWidgets);

      Future<void> ctrl(LogicalKeyboardKey k) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(k);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      // Panels.
      expect(find.text('Notas'), findsWidgets);
      expect(find.byTooltip('Ocultar notas (Ctrl+R)'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.keyR);
      expect(find.byTooltip('Mostrar notas (Ctrl+R)'), findsOneWidget);
      expect(find.byTooltip('Mostrar contexto, comentarios y archivos (Ctrl+L)'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.keyL);
      expect(find.byTooltip('Ocultar panel izquierdo (Ctrl+L)'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.keyL);
      expect(find.byTooltip('Mostrar contexto, comentarios y archivos (Ctrl+L)'), findsOneWidget);

      // Ctrl+G opens the left panel straight on the diff's file tree; again
      // closes it. Ctrl+E does the same with the folder tab ("Archivos").
      await ctrl(LogicalKeyboardKey.keyG);
      expect(find.byType(FilesTab), findsOneWidget);
      expect(find.text('greet.ts'), findsOneWidget);
      expect(find.text('src'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.keyG);
      expect(find.byTooltip('Mostrar contexto, comentarios y archivos (Ctrl+L)'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.keyE);
      expect(find.text('Ninguna carpeta abierta'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.keyG);
      expect(find.byType(FilesTab), findsOneWidget, reason: 'Ctrl+G switches tabs when the panel is open');
      await ctrl(LogicalKeyboardKey.keyG);
      expect(find.byTooltip('Mostrar contexto, comentarios y archivos (Ctrl+L)'), findsOneWidget);
      await ctrl(LogicalKeyboardKey.keyL);

      // Search.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('Buscar en los patches visibles'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'return');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^1 de \d+$')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^2 de \d+$')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Buscar en los patches visibles'), findsNothing);

      // Sticky header: scroll into the second file and check a pinned copy exists.
      final list = tester.widget<Scrollable>(
        find.descendant(of: find.byType(DiffView), matching: find.byType(Scrollable)).first,
      );
      final c = list.controller!;
      expect(c.position.maxScrollExtent, greaterThan(300));
      c.jumpTo(300);
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is FileHeaderRow && w.sticky), findsOneWidget);
      c.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is FileHeaderRow && w.sticky), findsNothing);

      // Viewed checkbox collapses the file.
      expect(find.textContaining('0/'), findsOneWidget);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(find.textContaining('1/'), findsOneWidget);

      shell.closeReview();
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    },
  );

  testWidgets('Ctrl+P opens the go-to-file menu and jumps to the picked file', (tester) async {
    final shell = await _pumpWorkspace(tester, const Size(1440, 480));
    Future<void> ctrlP() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    expect(find.byTooltip('Ir a archivo (Ctrl+P)'), findsOneWidget);
    final c = tester
        .widget<Scrollable>(find.descendant(of: find.byType(DiffView), matching: find.byType(Scrollable)).first)
        .controller!;
    expect(c.offset, 0);

    // Escape closes it without moving.
    await ctrlP();
    expect(find.byType(QuickPicker), findsOneWidget);
    expect(find.text('Ir a archivo del patch…'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(QuickPicker), findsNothing);
    expect(c.offset, 0);

    // Picking the last file scrolls the pane to it, like the toolbar button.
    await ctrlP();
    final rows = find.descendant(of: find.byType(QuickPicker), matching: find.byType(InkWell));
    expect(rows, findsWidgets);
    await tester.tap(rows.last);
    await tester.pumpAndSettle();
    expect(find.byType(QuickPicker), findsNothing);
    expect(c.offset, greaterThan(0));

    // Typing filters (Spotlight-like) and Enter goes to the first match.
    c.jumpTo(0);
    await tester.pumpAndSettle();
    await ctrlP();
    final all = tester.widgetList(rows).length;
    final field = find.descendant(of: find.byType(QuickPicker), matching: find.byType(TextField));
    await tester.enterText(field, 'zzz-nothing');
    await tester.pump();
    expect(find.text('Ningún archivo coincide'), findsOneWidget);
    await tester.enterText(field, '');
    await tester.pump();
    expect(tester.widgetList(rows).length, all);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });

  testWidgets('code text can be selected, copied and sent to the search', (tester) async {
    final shell = await _pumpWorkspace(tester, const Size(1440, 800));
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    Finder lineText(String text) => find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == text);
    const line = 'export function greet(name: string): string {';
    final rect = tester.getRect(lineText(line));
    final cw = rect.width / line.length;
    Offset at(Rect r, int col) => Offset(r.left + (col + 0.5) * cw, r.center.dy);
    Offset boundary(Rect r, int col) => Offset(r.left + col * cw + 1, r.center.dy);

    // Double click selects the word.
    final word = at(rect, line.indexOf('greet') + 2);
    await tester.tapAt(word);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(word);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(clipboard, 'greet');

    // Ctrl+F prefills the search and lands on the selected occurrence
    // (case-insensitive: "Greeting" and the deleted line come before it).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.descendant(of: find.byType(DiffSearchBar), matching: find.byType(TextField)),
    );
    expect(field.controller!.text, 'greet');
    expect(find.text('3 de 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // Dragging across lines copies them joined by newlines.
    // (wait out the double-click window so this press isn't a triple click)
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
    final next = tester.getRect(lineText('  /* say hi'));
    final g = await tester.startGesture(boundary(rect, 7));
    await tester.pump();
    await g.moveTo(boundary(next, 6));
    await tester.pump();
    await g.up();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(clipboard, 'function greet(name: string): string {\n  /* s');

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });

  test('code span paints the selection and the selected line break', () {
    const line = DiffLine(LineKind.add, null, 1, 'abc');
    final span = buildCodeSpan(line, const TextStyle(), const [], selection: (start: 1, end: 4));
    final parts = [for (final c in span.children!) (c as TextSpan).text];
    expect(parts, ['a', 'bc', ' ']);
    expect((span.children![1] as TextSpan).style!.backgroundColor, isNotNull);
  });

  testWidgets('Ctrl+A selects the focused file, paths copy, whole files take comments, the tree jumps to files', (
    tester,
  ) async {
    final shell = await _pumpWorkspace(tester, const Size(1440, 480));
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    Future<void> ctrl(LogicalKeyboardKey k) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(k);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    // Ctrl+A: every line of the clicked file (unified: both sides).
    final parsed = parsePatch(_raw);
    final expected = [
      for (final h in parsed.files.first.hunks)
        for (final l in h.lines)
          if (l.kind != LineKind.noNewline) l.text,
    ].join('\n');
    final r = tester.getRect(
      find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == '// Greeting helpers'),
    );
    await tester.tapAt(Offset(r.left + 30, r.center.dy));
    await tester.pump();
    await ctrl(LogicalKeyboardKey.keyA);
    await ctrl(LogicalKeyboardKey.keyC);
    expect(clipboard, expected);

    // Copy icon next to the file name copies its relative path.
    await tester.tap(find.byTooltip('Copiar ruta relativa').first);
    await tester.pump();
    expect(clipboard, 'src/greet.ts');
    await tester.pump(const Duration(seconds: 2));

    // Whole-file comment from the header button.
    await tester.tap(find.byTooltip('Comentar el archivo completo (Ctrl+clic lo agrega a la selección)').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Comentar 1 archivo completo'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Escribe un comentario…'), 'Falta un test');
    await ctrl(LogicalKeyboardKey.enter);
    expect(find.byType(CommentRow), findsOneWidget);
    final c = tester.widget<DiffView>(find.byType(DiffView)).workspace.comments.single;
    expect(c.anchors.single.isWholeFile, isTrue);
    expect(c.anchors.single.path, 'src/greet.ts');
    expect(find.byType(CommentRow), findsOneWidget);
    expect(find.text('archivo completo'), findsOneWidget);

    // File tree: clicking a file scrolls the diff to it.
    await ctrl(LogicalKeyboardKey.keyG);
    final list = tester.widget<Scrollable>(
      find.descendant(of: find.byType(DiffView), matching: find.byType(Scrollable)).first,
    );
    expect(list.controller!.offset, 0);
    await tester.tap(find.descendant(of: find.byType(FilesTab), matching: find.text('app.css')));
    await tester.pumpAndSettle();
    expect(list.controller!.offset, greaterThan(100));

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });

  testWidgets('inline comments show their whole text; cards copy path + lines and jump without editing', (
    tester,
  ) async {
    const text = 'Primera línea\nSegunda línea\nTercera línea\nCuarta línea\nQuinta línea';
    final shell = await _pumpWorkspace(
      tester,
      const Size(1440, 900),
      comments: [
        ReviewComment(
          id: 'c1',
          anchors: const [
            LineAnchor(patchId: 'p1', path: 'src/greet.ts', newLine: 2),
            LineAnchor(patchId: 'p1', path: 'src/greet.ts', newLine: 3),
          ],
          labelIds: const [],
          text: text,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        ),
      ],
    );
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    // Inline card: not clamped, its row grows with the text.
    final row = find.byType(CommentRow);
    expect(row, findsOneWidget);
    expect(tester.getSize(row).height, greaterThan(DiffMetrics.comment + 40));
    final para = tester.renderObject<RenderParagraph>(
      find.descendant(of: row, matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == text)),
    );
    expect(para.didExceedMaxLines, isFalse);
    expect(para.size.height, lessThanOrEqualTo(tester.getSize(row).height));

    await tester.tap(find.descendant(of: row, matching: find.byTooltip('Copiar ruta y líneas')));
    await tester.pump();
    expect(clipboard, 'src/greet.ts L2-L3');
    await tester.pump(const Duration(seconds: 2));

    // Side panel card: every action hidden until hovered.
    final ws = tester.widget<DiffView>(find.byType(DiffView)).workspace;
    ws.openLeftTab(1);
    await tester.pumpAndSettle();
    final card = find.byType(CommentCard);
    expect(card, findsOneWidget);
    bool shown(String tip) => tester
        .widget<Visibility>(
          find.ancestor(
            of: find.descendant(of: card, matching: find.byTooltip(tip)),
            matching: find.byType(Visibility),
          ),
        )
        .visible;
    const tips = ['Copiar comentario', 'Copiar ruta y líneas', 'Denegar', 'Editar', 'Eliminar'];
    for (final t in tips) {
      expect(shown(t), isFalse, reason: t);
    }
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(card));
    await tester.pump();
    for (final t in tips) {
      expect(shown(t), isTrue, reason: t);
    }

    await tester.tap(find.descendant(of: card, matching: find.byTooltip('Copiar ruta y líneas')));
    await tester.pump();
    expect(clipboard, 'src/greet.ts L2-L3');
    await tester.pump(const Duration(seconds: 2));

    // Clicking the card goes to the comment without opening the composer.
    await tester.tap(find.descendant(of: card, matching: find.text('src/greet.ts L2-L3')));
    await tester.pumpAndSettle();
    expect(find.byType(CommentComposer), findsNothing);
    // The edit button still opens it.
    await tester.tap(find.descendant(of: card, matching: find.byTooltip('Editar')));
    await tester.pumpAndSettle();
    expect(find.byType(CommentComposer), findsOneWidget);

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });

  ReviewComment comment(String id, List<LineAnchor> anchors, {String text = 'texto'}) => ReviewComment(
    id: id,
    anchors: anchors,
    labelIds: const [],
    text: text,
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
  );
  const greet = LineAnchor(patchId: 'p1', path: 'src/greet.ts', newLine: 2);
  const css = LineAnchor(patchId: 'p1', path: 'styles/app.css', newLine: 11);

  test('hiding comments is scoped to the review, a file or one card', () async {
    final dir = await Directory.systemTemp.createTemp('patchdeck_hidden');
    final repo = ReviewRepository(AppPaths(configDir: dir, dataDir: dir));
    final ws = await _workspace(
      repo,
      _review(
        comments: [
          comment('c1', [greet]),
          comment('both', [greet, css]),
        ],
      ),
    );
    expect(ws.allCommentsHidden, isFalse);

    // A comment spanning two files only closes in the toggled one.
    ws.toggleFileComments('p1', greet.path);
    expect(ws.fileCommentsHidden('p1', greet.path), isTrue);
    expect(ws.isCommentHidden('p1', css.path, 'both'), isFalse);
    expect(ws.allCommentsHidden, isFalse);

    // Partially hidden: the review toggle hides the rest, then shows all.
    ws.toggleAllComments();
    expect(ws.allCommentsHidden, isTrue);
    ws.toggleCommentHidden('p1', greet.path, 'c1');
    expect(ws.allCommentsHidden, isFalse);
    expect(ws.fileCommentsHidden('p1', greet.path), isFalse);
    expect(ws.fileCommentsHidden('p1', css.path), isTrue);
    ws.toggleAllComments();
    expect(ws.allCommentsHidden, isTrue);
    ws.toggleAllComments();
    expect(ws.fileCommentsHidden('p1', css.path), isFalse);
    expect(ws.isCommentHidden('p1', greet.path, 'both'), isFalse);

    // A file without comments has nothing to hide.
    expect(ws.fileCommentsHidden('p1', 'nope'), isFalse);
    ws.dispose();
  });

  testWidgets('comments hide from the card, the file header and the top bar, and open when navigated to', (
    tester,
  ) async {
    final shell = await _pumpWorkspace(
      tester,
      const Size(1600, 1400),
      comments: [
        comment('c1', [greet], text: 'uno'),
        comment('c2', [css], text: 'dos'),
      ],
    );
    final open = find.byType(CommentRow), hidden = find.byType(HiddenCommentRow);
    void expectCards(int o, int h) {
      expect(open, findsNWidgets(o));
      expect(hidden, findsNWidgets(h));
    }

    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    expectCards(2, 0);
    // One card.
    await tap(find.byTooltip('Ocultar comentario').first);
    expectCards(1, 1);
    expect(tester.getSize(hidden).height, DiffMetrics.hiddenComment);
    expect(find.text('uno'), findsNothing);
    expect(find.byType(CommentComposer), findsNothing);
    await tap(find.byTooltip('Mostrar comentario'));
    expectCards(2, 0);

    // One file.
    await tap(find.byTooltip('Ocultar los comentarios del archivo').first);
    expectCards(1, 1);
    expect(find.text('dos'), findsOneWidget);
    await tap(find.byTooltip('Mostrar los comentarios del archivo'));
    expectCards(2, 0);

    // The whole review.
    await tap(find.byTooltip('Ocultar todos los comentarios'));
    expectCards(0, 2);
    await tap(find.byTooltip('Mostrar todos los comentarios'));
    expectCards(2, 0);
    await tap(find.byTooltip('Ocultar todos los comentarios'));

    // Going to a comment from the side panel opens only that one.
    final ws = tester.widget<DiffView>(find.byType(DiffView)).workspace;
    ws.openLeftTab(1);
    await tester.pumpAndSettle();
    final cards = find.byType(CommentCard);
    await tap(find.descendant(of: cards.first, matching: find.text('uno')));
    expectCards(1, 1);
    expect(find.descendant(of: open, matching: find.text('uno')), findsOneWidget);

    // So does editing it from there.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(cards.last));
    await tester.pump();
    await tap(find.descendant(of: cards.last, matching: find.byTooltip('Editar')));
    expectCards(2, 0);

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });

  testWidgets('hiding comments keeps the code being read in place', (tester) async {
    final shell = await _pumpWorkspace(
      tester,
      const Size(1440, 420),
      comments: [
        comment('c1', [greet], text: List.filled(12, 'línea').join('\n')),
      ],
    );
    final view = tester.widget<DiffView>(find.byType(DiffView));
    final ws = view.workspace;
    DiffLayout layout() => tester.widget<DiffView>(find.byType(DiffView)).layout;
    final row = layout().rows.indexWhere((r) => r.kind == RowKind.line && r.file == 1);
    view.controller.jumpTo(layout().offsets[row] - FileHeaderRow.boxHeight);
    await tester.pump();
    double top() => layout().offsets[row] - view.controller.offset;
    final before = top(), offset = view.controller.offset;

    ws.toggleAllComments();
    await tester.pumpAndSettle();
    expect(view.controller.offset, lessThan(offset));
    expect(top(), moreOrLessEquals(before));
    ws.toggleAllComments();
    await tester.pumpAndSettle();
    expect(view.controller.offset, moreOrLessEquals(offset));

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });
}
