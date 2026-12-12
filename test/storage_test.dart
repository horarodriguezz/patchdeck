import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:patchdeck/models/review.dart';
import 'package:patchdeck/services/app_paths.dart';
import 'package:patchdeck/services/json_store.dart';
import 'package:patchdeck/services/review_repository.dart';

void main() {
  test('atomic write replaces an existing file (also on Windows)', () async {
    final dir = await Directory.systemTemp.createTemp('patchdeck_store');
    final f = File('${dir.path}/a.json');
    await JsonStore.write(f, {'v': 1});
    await JsonStore.write(f, {'v': 2});
    expect(await JsonStore.read(f), {'v': 2});
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('concurrent writes to the same file neither throw nor leave temp files', () async {
    final dir = await Directory.systemTemp.createTemp('patchdeck_store');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/index.json');
    final payloads = [
      for (var i = 0; i < 20; i++) {'v': i, 'items': List.generate(200, (j) => 'item $i/$j')},
    ];
    // Different File instances, as two repositories on the same paths would use
    // (e.g. the watcher's index rewrite racing a save), plus readers meanwhile.
    await Future.wait([
      for (final p in payloads) JsonStore.write(File(f.path), p, pretty: p['v'] as int > 9),
      for (var i = 0; i < 20; i++) JsonStore.read(f),
    ]);
    final last = await JsonStore.read(f);
    expect(last, payloads.last, reason: 'writes to one path are applied in call order');
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('a write that fails cleans up its temp file and does not block the next one', () async {
    final dir = await Directory.systemTemp.createTemp('patchdeck_store');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/a.json');
    await expectLater(JsonStore.write(f, {'bad': Object()}), throwsA(isA<JsonUnsupportedObjectError>()));
    await JsonStore.write(f, {'v': 3});
    expect(await JsonStore.read(f), {'v': 3});
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('review repository round trip and index', () async {
    final dir = await Directory.systemTemp.createTemp('patchdeck_repo');
    final repo = ReviewRepository(AppPaths(configDir: dir, dataDir: dir));
    final r = Review(id: 'r1', title: 'Uno', createdAt: DateTime(2024), updatedAt: DateTime(2024));
    await repo.save(r);
    r.title = 'Dos';
    await repo.save(r);
    expect((await repo.list()).single.title, 'Dos');
    expect((await ReviewRepository(AppPaths(configDir: dir, dataDir: dir)).load('r1'))!.title, 'Dos');
    await repo.delete('r1');
    expect(await repo.list(), isEmpty);
  });
}
