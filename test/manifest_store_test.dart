import 'dart:io';

import 'package:claude_sync/src/errors.dart';
import 'package:claude_sync/src/manifest/manifest_store.dart';
import 'package:claude_sync/src/manifest/repository_entry.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

RepositoryEntry entry(String name, {String owner = 'Owner'}) => RepositoryEntry(
  name: name,
  owner: owner,
  repo: '.claude',
  branch: 'main',
  root: '',
  activate: true,
  include: RepositoryEntry.defaultInclude,
  exclude: RepositoryEntry.defaultExclude,
);

void main() {
  late Directory temp;
  late ManifestStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('claude_sync_manifest_');
    store = ManifestStore(p.join(temp.path, 'claude-sync.yaml'));
  });
  tearDown(() => temp.delete(recursive: true));

  test('a missing manifest loads as empty', () async {
    expect(await store.load(), isEmpty);
  });

  test('add creates the file and round-trips every field', () async {
    await store.add(entry('alexcr97', owner: 'AlexCR97'));

    final loaded = (await store.load()).single;
    expect(loaded.name, 'alexcr97');
    expect(loaded.url, 'https://github.com/AlexCR97/.claude');
    expect(loaded.root, '');
    expect(loaded.activate, isTrue);
    expect(loaded.include, RepositoryEntry.defaultInclude);
    expect(loaded.exclude, RepositoryEntry.defaultExclude);
  });

  test('add and remove keep hand-written comments', () async {
    await File(store.path).writeAsString(
      '# My external Claude repos\n'
      'repositories:\n'
      '  # first one\n'
      '  - name: one\n'
      '    url: https://github.com/one/.claude\n'
      '    branch: main\n',
    );

    await store.add(entry('two'));
    expect(await File(store.path).readAsString(), contains('# My external Claude repos'));
    expect((await store.load()).map((e) => e.name), ['one', 'two']);

    expect(await store.remove('ONE'), isTrue);
    expect(await File(store.path).readAsString(), contains('# My external Claude repos'));
    expect((await store.load()).map((e) => e.name), ['two']);
    expect(await store.remove('missing'), isFalse);
  });

  test('rejects duplicate names', () async {
    await store.add(entry('dup'));
    expect(() => store.add(entry('dup')), throwsA(isA<ClaudeSyncException>()));
  });
}
