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
import 'package:patchdeck/state/settings_controller.dart';
import 'package:patchdeck/state/shell_controller.dart';
import 'package:patchdeck/state/view_history.dart';
import 'package:patchdeck/state/viewed_file.dart';
import 'package:patchdeck/state/workspace_controller.dart';
import 'package:patchdeck/ui/diff/diff_rows.dart';
import 'package:patchdeck/ui/workspace/file_tab_bar.dart';
import 'package:patchdeck/ui/workspace/file_view.dart';
import 'package:patchdeck/ui/workspace/folder_file_picker.dart';
import 'package:patchdeck/ui/workspace/folder_tab.dart';
import 'package:patchdeck/ui/workspace/search_bar.dart';

/// Files of the "Archivos" folder opened in the workspace, in tabs: they
/// replace the diff, Ctrl+F searches the current one, Ctrl+P lists the
/// folder's files and Esc closes them one by one, back to the diff.

final _raw = File('test/fixtures/sample.patch').readAsStringSync();

Directory _tempDir(String name) {
  final d = Directory.systemTemp.createTempSync(name);
  addTearDown(() => d.deleteSync(recursive: true));
  return d;
}

void main() {
  test('files are read numbered, highlighted, and refused when binary', () async {
    final dir = _tempDir('patchdeck_viewed');
    final ts = File('${dir.path}/a.ts')..writeAsStringSync('const a = 1;\r\nreturn a;\n');
    final text = await readViewedFile(ts.path, highlight: true) as ViewedText;
    expect(text.lines.map((l) => l.text), ['const a = 1;', 'return a;']);
    expect(text.lines.last.newNo, 2);
    expect(text.lines.first.spans, isNotNull);
    final bin = File('${dir.path}/b.bin')..writeAsBytesSync([1, 0, 2]);
    expect(await readViewedFile(bin.path, highlight: true), isA<ViewedProblem>());
    expect(await readViewedFile('${dir.path}/nope', highlight: true), isA<ViewedProblem>());
  });

  test('the Ctrl+P list skips heavy folders and filters by words', () async {
    final dir = _tempDir('patchdeck_list');
    for (final f in ['src/app.ts', 'src/ui/app_view.ts', 'README.md', 'node_modules/x/app.js', '.git/HEAD']) {
      File('${dir.path}/$f')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
    }
    final all = await listFolderFiles(dir.path);
    expect(all, ['README.md', 'src/app.ts', 'src/ui/app_view.ts']);
    expect(filterFolderFiles(all, 'app'), ['src/app.ts', 'src/ui/app_view.ts']);
    expect(filterFolderFiles(all, 'ui app'), ['src/ui/app_view.ts']);
    expect(filterFolderFiles(all, 'zzz'), isEmpty);
  });

  test('file tabs: closing the current one shows its neighbour, the last one goes back', () async {
    final root = _tempDir('patchdeck_tabs');
    final [a, b, c] = [
      for (final n in ['a', 'b', 'c']) (File('${root.path}/$n.txt')..writeAsStringSync(n)).path,
    ];
    final tmp = _tempDir('patchdeck_tabs_data');
    final now = DateTime(2024);
    final ws = WorkspaceController(
      repo: ReviewRepository(
        AppPaths(configDir: Directory('${tmp.path}/c'), dataDir: Directory('${tmp.path}/d')),
      ),
      review: Review(id: 'r1', title: 'R', createdAt: now, updatedAt: now, folder: root.path),
      highlight: false,
    );
    Future<String> shown() async {
      while (ws.openedContent == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return (ws.openedContent! as ViewedText).lines.single.text;
    }

    ws.openDiagrams();
    ws.openFile(a);
    ws.openFile(b);
    ws.openFile(a);
    expect(ws.openFiles, [a, b], reason: 'a file has one tab');
    ws.openFile(c);
    expect(ws.openFiles, [a, c, b], reason: 'a new tab goes after the current one');
    expect(await shown(), 'c');

    ws.closeFile(a);
    expect(ws.openedFile, c, reason: 'closing another tab leaves the current one');
    ws.closeFile(c);
    expect(ws.openedFile, b);
    expect(await shown(), 'b');
    ws.back();
    expect(ws.openFiles, isEmpty);
    expect(ws.page, isA<DiagramsPage>(), reason: 'back to the view the files were opened from');

    // Leaving for the diff keeps the tabs for the next time.
    ws.openFile(a);
    ws.openFile(b);
    ws.closeDiagrams();
    ws.revealFile('nope', 0);
    expect(ws.page, isA<DiffPage>());
    ws.selectFile(a);
    expect(await shown(), 'a');
    expect(ws.openFiles, [a, b]);
    ws.closeAllFiles();
    expect(ws.openFiles, isEmpty);
    expect(ws.page, isA<DiffPage>());
    ws.dispose();
  });

  testWidgets('an opened file replaces the diff; Ctrl+F searches it, Ctrl+P opens another, Esc closes them', (tester) async {
    tester.view.physicalSize = const Size(1440, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final onError = FlutterError.onError;
    FlutterError.onError = (d) {
      if (d.exceptionAsString().contains('overflowed')) return;
      onError?.call(d);
    };
    addTearDown(() => FlutterError.onError = onError);

    final root = _tempDir('patchdeck_root');
    File('${root.path}/main.ts').writeAsStringSync('const greet = 1;\n// greet twice: greet\nexport {};\n');
    File('${root.path}/lib/other.ts')
      ..createSync(recursive: true)
      ..writeAsStringSync('other file\n');

    final tmp = _tempDir('patchdeck_fv');
    final paths = AppPaths(configDir: Directory('${tmp.path}/c'), dataDir: Directory('${tmp.path}/d'));
    final repo = ReviewRepository(paths);
    final review = Review(
      id: 'r1',
      title: 'Review',
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
      patches: [PatchEntry(id: 'p1', name: 'A', raw: _raw, createdAt: DateTime(2024))],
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

    Future<void> ctrl(LogicalKeyboardKey k) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(k);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle();
    }

    for (var i = 0; i < 50 && find.byType(FileHeaderRow).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(find.byType(FileHeaderRow), findsWidgets);

    // Ctrl+E: the folder tab; click a file → it alone, the diff unmounted.
    await ctrl(LogicalKeyboardKey.keyE);
    expect(find.byType(FolderTab), findsOneWidget);
    expect(find.text('Ninguna carpeta abierta'), findsOneWidget);
    // As if picked by hand (or by an agent through the MCP server).
    tester.widget<FolderTab>(find.byType(FolderTab)).workspace.setFolder(root.path);
    await settle();
    await tester.tap(find.descendant(of: find.byType(FolderTab), matching: find.text('main.ts')));
    await settle();
    expect(find.byType(FileView), findsOneWidget);
    expect(find.byType(FileHeaderRow), findsNothing);
    expect(find.textContaining('export {};', findRichText: true), findsOneWidget);

    // Ctrl+F searches the file.
    await ctrl(LogicalKeyboardKey.keyF);
    expect(find.text('Buscar en el archivo'), findsOneWidget);
    await tester.enterText(find.descendant(of: find.byType(DiffSearchBar), matching: find.byType(TextField)), 'greet');
    await tester.pump(const Duration(milliseconds: 200));
    await settle();
    expect(find.text('1 de 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle();
    expect(find.text('2 de 3'), findsOneWidget);

    // Ctrl+P lists the folder's files and opens the chosen one.
    await ctrl(LogicalKeyboardKey.keyP);
    expect(find.text('Ir a archivo de la carpeta…'), findsOneWidget);
    expect(find.textContaining('main.ts', findRichText: true), findsWidgets);
    await tester.enterText(find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)), 'other');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle();
    expect(find.textContaining('other file', findRichText: true), findsOneWidget);
    expect(find.text('Sin resultados'), findsOneWidget, reason: 'the search follows the new file');

    // Both have a tab; clicking one shows it.
    Finder tab(String name) => find.descendant(of: find.byType(FileTabBar), matching: find.text(name));
    expect(tab('main.ts'), findsOneWidget);
    expect(tab('other.ts'), findsOneWidget);
    await tester.tap(tab('main.ts'));
    await settle();
    expect(find.textContaining('export {};', findRichText: true), findsOneWidget);
    expect(find.text('3 resultados'), findsOneWidget, reason: 'the search follows the tab');

    // Esc: the search bar, then each file → the diff is back.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(find.text('Buscar en el archivo'), findsNothing);
    expect(tab('main.ts'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(tab('main.ts'), findsNothing);
    expect(find.textContaining('other file', findRichText: true), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(find.byType(FileView), findsNothing);
    expect(find.byType(FileHeaderRow), findsWidgets);

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });
}
