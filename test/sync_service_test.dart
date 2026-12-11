import 'dart:io';

import 'package:claude_sync/src/claude_home.dart';
import 'package:claude_sync/src/downloader/downloader.dart';
import 'package:claude_sync/src/errors.dart';
import 'package:claude_sync/src/manifest/manifest_store.dart';
import 'package:claude_sync/src/lock/lock_store.dart';
import 'package:claude_sync/src/manifest/repository_entry.dart';
import 'package:claude_sync/src/sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fake_github_client.dart';

RepositoryEntry entryFor(String name, String owner, {bool activate = true}) => RepositoryEntry(
  name: name,
  owner: owner,
  repo: '.claude',
  branch: 'main',
  root: '',
  activate: activate,
  include: RepositoryEntry.defaultInclude,
  exclude: RepositoryEntry.defaultExclude,
);

void main() {
  late Directory temp;
  late ClaudeHome home;
  late StringBuffer out;
  late StringBuffer err;

  final alex = entryFor('alexcr97', 'AlexCR97');

  SyncService serviceFor(FakeGitHubClient client) => SyncService(client: client, home: home, out: out, err: err);
  File homeFile(String path) => File(home.resolve(path));
  Directory homeDir(String path) => Directory(home.resolve(path));

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('claude_sync_service_');
    home = ClaudeHome(temp.path);
    out = StringBuffer();
    err = StringBuffer();

    // Content Claude Code and the user own, which must survive every operation.
    await homeFile('skills/synced/docx/SKILL.md').create(recursive: true);
    await homeFile('skills/.trash/old/SKILL.md').create(recursive: true);
    await homeFile('skills/mine/SKILL.md').create(recursive: true);
    await homeFile('rules/my-rule.md').create(recursive: true);
  });
  tearDown(() => temp.delete(recursive: true));

  final alexFiles = {
    'rules/solid.md': 'solid',
    'rules/nested/ddd.md': 'ddd',
    'rules/notes.txt': 'not a rule',
    'skills/ticket-create/SKILL.md': 'create',
    'skills/ticket-common/ticket.py': 'print()',
    'skills/synced/SKILL.md': 'tries to overwrite a reserved folder',
    'skills/mine/SKILL.md': 'clashes with a user skill',
    'docs/agents/domain.md': 'docs',
  };

  test('sync downloads and activates rules and skills', () async {
    final client = FakeGitHubClient(alexFiles);
    final lock = await serviceFor(client).sync(alex, LockFile.empty);
    final repositoryLock = lock.repositories['alexcr97']!;

    expect(homeFile('external/AlexCR97/.claude/docs/agents/domain.md').existsSync(), isTrue);
    expect(homeFile('rules/external/alexcr97/solid.md').readAsStringSync(), 'solid');
    expect(homeFile('rules/external/alexcr97/nested/ddd.md').existsSync(), isTrue);
    expect(homeFile('rules/external/alexcr97/notes.txt').existsSync(), isFalse);
    expect(homeFile('skills/ticket-create/SKILL.md').existsSync(), isTrue);
    expect(homeFile('skills/ticket-common/ticket.py').existsSync(), isTrue, reason: 'support folders are copied too');
    expect(homeDir('docs').existsSync(), isFalse, reason: 'docs are mirrored, not activated');

    expect(homeFile('skills/synced/docx/SKILL.md').existsSync(), isTrue);
    expect(homeFile('skills/synced/SKILL.md').existsSync(), isFalse);
    expect(homeFile('skills/mine/SKILL.md').readAsStringSync(), isEmpty, reason: 'user skill is not overwritten');
    expect(err.toString(), contains('skills/mine already exists'));
    expect(err.toString(), contains('skills/synced is managed by Claude Code'));

    expect(repositoryLock.commitSha, client.commitSha);
    expect(repositoryLock.mirror, 'external/AlexCR97/.claude');
    expect(repositoryLock.activated, [
      'rules/external/alexcr97/nested/ddd.md',
      'rules/external/alexcr97/solid.md',
      'skills/ticket-common',
      'skills/ticket-create',
    ]);
    expect(repositoryLock.history.single.from, isNull);
  });

  test('a second sync with no remote change downloads nothing', () async {
    final client = FakeGitHubClient(alexFiles);
    final service = serviceFor(client);
    var lock = await service.sync(alex, LockFile.empty);
    client.downloaded.clear();

    lock = await service.sync(alex, lock);

    expect(client.downloaded, isEmpty);
    expect(out.toString(), contains('up to date'));
    expect(lock.repositories['alexcr97']!.history, hasLength(1));
  });

  test('local drift in the mirror is repaired on the next sync', () async {
    final client = FakeGitHubClient(alexFiles);
    final service = serviceFor(client);
    var lock = await service.sync(alex, LockFile.empty);

    await homeFile('external/AlexCR97/.claude/rules/solid.md').writeAsString('edited');
    expect(await service.downloader.findDrift(alex, lock.repositories['alexcr97']!), [
      'modified  external/AlexCR97/.claude/rules/solid.md',
    ]);

    client.downloaded.clear();
    lock = await service.sync(alex, lock);

    expect(client.downloaded, ['rules/solid.md']);
    expect(homeFile('rules/external/alexcr97/solid.md').readAsStringSync(), 'solid');
  });

  test('resolver drift detects edited activated copies', () async {
    final service = serviceFor(FakeGitHubClient(alexFiles));
    final lock = await service.sync(alex, LockFile.empty);

    await homeFile('skills/ticket-create/SKILL.md').writeAsString('edited');
    await homeFile('rules/external/alexcr97/solid.md').delete();

    expect(await service.resolver.findDrift(alex, lock.repositories['alexcr97']!), [
      'missing   rules/external/alexcr97/solid.md',
      'modified  skills/ticket-create/SKILL.md',
    ]);
  });

  test('upstream removals deactivate stale rules and skills', () async {
    final client = FakeGitHubClient(alexFiles);
    final service = serviceFor(client);
    var lock = await service.sync(alex, LockFile.empty);

    client.setFiles({'rules/solid.md': 'solid'});
    lock = await service.sync(alex, lock);

    expect(lock.repositories['alexcr97']!.activated, ['rules/external/alexcr97/solid.md']);
    expect(homeDir('skills/ticket-create').existsSync(), isFalse);
    expect(homeDir('rules/external/alexcr97/nested').existsSync(), isFalse);
    expect(homeFile('skills/mine/SKILL.md').existsSync(), isTrue);
  });

  test('force overwrites a clashing user skill', () async {
    final lock = await serviceFor(FakeGitHubClient(alexFiles)).sync(alex, LockFile.empty, force: true);

    expect(homeFile('skills/mine/SKILL.md').readAsStringSync(), 'clashes with a user skill');
    expect(lock.repositories['alexcr97']!.activated, contains('skills/mine'));
    expect(homeFile('skills/synced/docx/SKILL.md').existsSync(), isTrue, reason: 'reserved even with force');
  });

  test('two repositories providing the same skill: first wins, force takes it over', () async {
    final other = entryFor('other', 'Other');
    var lock = await serviceFor(FakeGitHubClient({'skills/shared/SKILL.md': 'alex'})).sync(alex, LockFile.empty);

    final otherClient = FakeGitHubClient({'skills/shared/SKILL.md': 'other'});
    lock = await serviceFor(otherClient).sync(other, lock);
    expect(err.toString(), contains('skills/shared is already provided by "alexcr97"'));
    expect(homeFile('skills/shared/SKILL.md').readAsStringSync(), 'alex');

    lock = await serviceFor(otherClient).activate(other, lock, force: true);
    expect(homeFile('skills/shared/SKILL.md').readAsStringSync(), 'other');
    expect(lock.repositories['other']!.activated, ['skills/shared']);
    expect(lock.repositories['alexcr97']!.activated, isEmpty);
  });

  test('activate: false removes activated content but keeps the mirror', () async {
    final service = serviceFor(FakeGitHubClient(alexFiles));
    var lock = await service.sync(alex, LockFile.empty);

    lock = await service.activate(entryFor('alexcr97', 'AlexCR97', activate: false), lock);

    expect(lock.repositories['alexcr97']!.activated, isEmpty);
    expect(homeDir('skills/ticket-create').existsSync(), isFalse);
    expect(homeDir('rules/external').existsSync(), isFalse);
    expect(homeFile('external/AlexCR97/.claude/rules/solid.md').existsSync(), isTrue);
  });

  test('remove deletes everything it owns and nothing else', () async {
    final service = serviceFor(FakeGitHubClient(alexFiles));
    var lock = await service.sync(alex, LockFile.empty);

    lock = await service.remove('alexcr97', lock);

    expect(lock.repositories, isEmpty);
    expect(homeDir('external/AlexCR97').existsSync(), isFalse);
    expect(homeDir('rules/external').existsSync(), isFalse);
    expect(homeDir('skills/ticket-create').existsSync(), isFalse);
    expect(homeFile('rules/my-rule.md').existsSync(), isTrue);
    expect(homeFile('skills/mine/SKILL.md').existsSync(), isTrue);
    expect(homeFile('skills/synced/docx/SKILL.md').existsSync(), isTrue);
    expect(homeFile('skills/.trash/old/SKILL.md').existsSync(), isTrue);
  });

  test('a lock pointing outside managed folders is refused', () async {
    final service = serviceFor(FakeGitHubClient(alexFiles));
    final lock = await service.sync(alex, LockFile.empty);
    final tampered = lock.withRepository('alexcr97', lock.repositories['alexcr97']!.withActivated(['skills/synced']));

    await expectLater(service.remove('alexcr97', tampered), throwsA(isA<ClaudeSyncException>()));
    expect(homeFile('skills/synced/docx/SKILL.md').existsSync(), isTrue);
  });

  test('the lock round-trips through JSON', () async {
    final lock = await serviceFor(FakeGitHubClient(alexFiles)).sync(alex, LockFile.empty);
    final store = LockStore(p.join(temp.path, 'claude-sync.lock.json'));

    await store.save(lock);
    final loaded = await store.load();

    expect(loaded.toJson(), lock.toJson());
  });

  test('a pinned repository stays on its commit while the branch moves', () async {
    final client = FakeGitHubClient(alexFiles);
    final pin = client.commitSha;
    final pinned = RepositoryEntry(
      name: alex.name,
      owner: alex.owner,
      repo: alex.repo,
      branch: alex.branch,
      root: alex.root,
      activate: true,
      include: alex.include,
      exclude: alex.exclude,
      pin: pin,
    );

    client.setFiles({...alexFiles, 'rules/solid.md': 'changed upstream'});

    expect(await serviceFor(client).resolveCommit(pinned), pin);
    expect(await serviceFor(client).resolveCommit(alex), client.commitSha);
  });

  test('the pin round-trips through the manifest', () async {
    final manifest = ManifestStore(home.manifestPath);
    await manifest.add(alex);
    final sha = 'a' * 40;

    await manifest.setPin('alexcr97', sha);
    expect((await manifest.find('alexcr97'))!.pin, sha);

    await manifest.setPin('alexcr97', null);
    expect((await manifest.find('alexcr97'))!.pin, isNull);
    expect(() => RepositoryEntry.normalizePin('main'), throwsFormatException);
  });

  test('a repository over the size limit is refused before anything is downloaded', () async {
    final client = FakeGitHubClient(alexFiles);

    await expectLater(
      Downloader(client, home, maxTotalBytes: 10).sync(alex, client.commitSha),
      throwsA(isA<ClaudeSyncException>()),
    );
    expect(client.downloaded, isEmpty);
  });
}
