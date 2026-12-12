import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patchdeck/models/review.dart';
import 'package:patchdeck/services/app_paths.dart';
import 'package:patchdeck/services/review_repository.dart';
import 'package:patchdeck/state/sync_merge.dart';
import 'package:patchdeck/state/workspace_controller.dart';
import 'package:patchdeck/ui/workspace/folder_tab.dart';

/// The "Archivos" tab of the left panel: a folder of the file system, chosen
/// by the user or by an agent (MCP), saved with the review.

final _raw = File('test/fixtures/sample.patch').readAsStringSync();

Review _review({String? folder}) => Review(
  id: 'r1',
  title: 'Review',
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
  folder: folder,
  patches: [PatchEntry(id: 'p1', name: 'A', raw: _raw, createdAt: DateTime(2024))],
);

Directory _tempDir(String name) {
  final d = Directory.systemTemp.createTempSync(name);
  addTearDown(() => d.deleteSync(recursive: true));
  return d;
}

void main() {
  test('the folder is saved with the review and merged like the other fields', () {
    final r = _review(folder: '/home/u/repo');
    expect(Review.fromJson(r.toJson()).folder, '/home/u/repo');
    expect(_review().toJson().containsKey('folder'), isFalse);

    // Remote sets it, local didn't touch it: remote wins.
    final local = _review();
    final snap = ReviewSnapshot.of(local);
    mergeReviewInto(local, snap, _review(folder: '/x'));
    expect(local.folder, '/x');

    // Local changed it: local wins.
    final local2 = _review(folder: '/a');
    final snap2 = ReviewSnapshot.of(local2);
    local2.folder = '/b';
    mergeReviewInto(local2, snap2, _review(folder: '/c'));
    expect(local2.folder, '/b');
  });

  test('a folder set by another process opens the left panel on "Archivos"', () async {
    final tmp = _tempDir('patchdeck_folder_ws');
    final repo = ReviewRepository(AppPaths(configDir: Directory('${tmp.path}/c'), dataDir: Directory('${tmp.path}/d')));
    final ws = WorkspaceController(repo: repo, review: _review(), highlight: false);
    addTearDown(ws.dispose);
    expect(ws.leftOpen, isFalse);
    ws.applyExternal(_review(folder: tmp.path));
    expect(ws.folder, tmp.path);
    expect(ws.leftOpen, isTrue);
    expect(ws.leftTab, WorkspaceController.tabFiles);
  });

  testWidgets('empty until a folder is chosen; lists it lazily and opens files', (tester) async {
    final root = _tempDir('patchdeck_folder');
    Directory('${root.path}/src').createSync();
    File('${root.path}/src/greet.ts').writeAsStringSync('x');
    File('${root.path}/src/other.ts').writeAsStringSync('x');
    File('${root.path}/README.md').writeAsStringSync('x');

    final tmp = _tempDir('patchdeck_folder_repo');
    final repo = ReviewRepository(AppPaths(configDir: Directory('${tmp.path}/c'), dataDir: Directory('${tmp.path}/d')));
    final ws = WorkspaceController(repo: repo, review: _review(), highlight: false);
    await tester.runAsync(() async {
      for (var i = 0; i < 200 && ws.model('p1') == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });

    // The listing is real I/O: give it real time, a few rounds.
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ws,
            builder: (_, _) => FolderTab(workspace: ws, pickFolder: (_) async => root.path),
          ),
        ),
      ),
    );
    expect(find.text('Ninguna carpeta abierta'), findsOneWidget);

    await tester.tap(find.text('Abrir carpeta…'));
    await settle();
    expect(ws.folder, root.path);
    expect(find.text('src'), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
    expect(find.text('greet.ts'), findsNothing);

    await tester.tap(find.text('src'));
    await settle();
    expect(find.text('greet.ts'), findsOneWidget);
    expect(find.text('other.ts'), findsOneWidget);

    // Clicking a file opens it alone in the workspace (no patch info here).
    expect(find.textContaining('+'), findsNothing);
    await tester.tap(find.text('greet.ts'));
    await tester.pump();
    expect(ws.openedFile, '${root.path}/src/greet.ts');
    await tester.tap(find.text('other.ts'));
    await tester.pump();
    expect(ws.openedFile, '${root.path}/src/other.ts');

    await tester.tap(find.byTooltip('Cerrar carpeta'));
    await settle();
    expect(ws.folder, isNull);
    expect(ws.openedFile, isNull, reason: 'closing the folder closes its file');
    expect(find.text('Ninguna carpeta abierta'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    ws.dispose();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });
}
