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
import 'package:patchdeck/state/viewed_file.dart';
import 'package:patchdeck/ui/diff/diff_rows.dart';
import 'package:patchdeck/ui/workspace/file_view.dart';
import 'package:patchdeck/ui/workspace/folder_file_picker.dart';
import 'package:patchdeck/ui/workspace/folder_tab.dart';
import 'package:patchdeck/ui/workspace/search_bar.dart';

/// A file of the "Archivos" folder opened in the workspace: it replaces the
/// diff, Ctrl+F searches it, Ctrl+P lists the folder's files and Esc goes
/// back to the diff.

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

  testWidgets('an opened file replaces the diff; Ctrl+F searches it, Ctrl+P switches, Esc goes back', (tester) async {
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

    // Esc: first the search bar, then the file → the diff is back.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(find.text('Buscar en el archivo'), findsNothing);
    expect(find.byType(FileView), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(find.byType(FileView), findsNothing);
    expect(find.byType(FileHeaderRow), findsWidgets);

    shell.closeReview();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });
}
