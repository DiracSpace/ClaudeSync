import 'dart:io';

import 'package:claude_sync/src/claude_home.dart';
import 'package:claude_sync/src/git_ignore.dart';
import 'package:claude_sync/src/lock/lock_store.dart';
import 'package:claude_sync/src/manifest/manifest_store.dart';
import 'package:claude_sync/src/manifest/repository_entry.dart';
import 'package:claude_sync/src/sync_service.dart';
import 'package:test/test.dart';

import 'support/fake_github_client.dart';

void main() {
  late Directory temp;
  late ClaudeHome home;

  final alex = RepositoryEntry(
    name: 'alexcr97',
    owner: 'AlexCR97',
    repo: '.claude',
    branch: 'main',
    root: '',
    activate: true,
    include: RepositoryEntry.defaultInclude,
    exclude: RepositoryEntry.defaultExclude,
  );

  final files = {
    'rules/solid.md': 'solid',
    'skills/relay/SKILL.md': 'relay',
    'skills/relay/helper.py': 'print()',
    'docs/readme.md': 'docs',
  };

  SyncService serviceFor(FakeGitHubClient client, {bool gitIgnore = true}) =>
      SyncService(client: client, home: home, out: StringBuffer(), err: StringBuffer(), gitIgnore: gitIgnore);

  // Hermetic: ignore the machine's global and system git configuration.
  Future<ProcessResult> git(List<String> arguments) => Process.run(
    'git',
    arguments,
    workingDirectory: temp.path,
    environment: {'GIT_CONFIG_GLOBAL': Platform.isWindows ? 'NUL' : '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1'},
  );
  Future<bool> isIgnored(String path) async => (await git(['check-ignore', '-q', path])).exitCode == 0;
  File homeFile(String path) => File(home.resolve(path));

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('claude_sync_git_');
    home = ClaudeHome(temp.path);
    await git(['init', '-q']);
  });
  tearDown(() => temp.delete(recursive: true));

  test('everything claude-sync copies is ignored, and the user files are not', () async {
    await homeFile('rules/mine.md').create(recursive: true);
    await homeFile('skills/mine/SKILL.md').create(recursive: true);

    await serviceFor(FakeGitHubClient(files)).sync(alex, LockFile.empty);

    expect(await isIgnored('external/AlexCR97/.claude/docs/readme.md'), isTrue);
    expect(await isIgnored('rules/external/alexcr97/solid.md'), isTrue);
    expect(await isIgnored('skills/relay/SKILL.md'), isTrue);
    expect(await isIgnored('skills/relay/helper.py'), isTrue);
    expect(await isIgnored('claude-sync.lock.json'), isTrue);
    expect(await isIgnored('rules/mine.md'), isFalse);
    expect(await isIgnored('skills/mine/SKILL.md'), isFalse);

    final untracked = (await git(['ls-files', '--others', '--exclude-standard'])).stdout as String;
    expect(
      untracked.split('\n').where((line) => line.isNotEmpty),
      unorderedEquals(['rules/mine.md', 'skills/mine/SKILL.md']),
    );
  });

  test('the lock exclusion is written once and keeps existing lines', () async {
    final exclude = File('${temp.path}/.git/info/exclude');
    await exclude.writeAsString('# mine\nscratch/');
    final service = serviceFor(FakeGitHubClient(files));

    var lock = await service.sync(alex, LockFile.empty);
    lock = await service.activate(alex, lock);

    final lines = await exclude.readAsLines();
    expect(lines, containsAll(['# mine', 'scratch/']));
    expect(lines.where((line) => line == '/claude-sync.lock.json'), hasLength(1));
  });

  test('offline resolve adds the markers to folders that were copied before', () async {
    final service = serviceFor(FakeGitHubClient(files), gitIgnore: false);
    var lock = await service.sync(alex, LockFile.empty);
    expect(homeFile('skills/relay/.gitignore').existsSync(), isFalse);

    lock = await serviceFor(FakeGitHubClient(files)).activate(alex, lock);

    expect(homeFile('skills/relay/.gitignore').existsSync(), isTrue);
    expect(homeFile('rules/external/.gitignore').existsSync(), isTrue);
    expect(homeFile('external/.gitignore').existsSync(), isTrue);
  });

  test('nothing is written when gitIgnore is off or the home is not a git repository', () async {
    await serviceFor(FakeGitHubClient(files), gitIgnore: false).sync(alex, LockFile.empty);
    expect(homeFile('skills/relay/.gitignore').existsSync(), isFalse);
    expect(homeFile('external/.gitignore').existsSync(), isFalse);
    expect(
      await homeFile('.git/info/exclude').exists() ? await homeFile('.git/info/exclude').readAsString() : '',
      isNot(contains('lock')),
    );

    final plain = await Directory.systemTemp.createTemp('claude_sync_plain_');
    addTearDown(() => plain.delete(recursive: true));
    home = ClaudeHome(plain.path);
    await serviceFor(FakeGitHubClient(files)).sync(alex, LockFile.empty);
    expect(homeFile('skills/relay/.gitignore').existsSync(), isFalse);
  });

  test('remove deletes the markers and leaves no empty rules/external', () async {
    final service = serviceFor(FakeGitHubClient(files));
    var lock = await service.sync(alex, LockFile.empty);

    lock = await service.remove('alexcr97', lock);

    expect(Directory(home.resolve('skills/relay')).existsSync(), isFalse);
    expect(Directory(home.resolve('rules/external')).existsSync(), isFalse);
    expect(homeFile('external/.gitignore').existsSync(), isFalse);
  });

  test('a .gitignore the user wrote is never deleted by remove', () async {
    final service = serviceFor(FakeGitHubClient(files));
    var lock = await service.sync(alex, LockFile.empty);
    await homeFile('external/.gitignore').writeAsString('mine\n');

    lock = await service.remove('alexcr97', lock);

    expect(homeFile('external/.gitignore').readAsStringSync(), 'mine\n');
  });

  test('an upstream .gitignore is replaced by the marker and is not reported as drift', () async {
    final service = serviceFor(FakeGitHubClient({...files, 'skills/relay/.gitignore': '__pycache__/\n'}));
    final lock = await service.sync(alex, LockFile.empty);

    expect(homeFile('skills/relay/.gitignore').readAsStringSync(), GitIgnore.markerContent);
    expect(await service.resolver.findDrift(alex, lock.repositories['alexcr97']!), isEmpty);
  });

  test('a nested upstream .gitignore is left alone and edits to it are reported as drift', () async {
    final service = serviceFor(FakeGitHubClient({...files, 'skills/relay/sub/.gitignore': 'build/\n'}));
    final lock = await service.sync(alex, LockFile.empty);

    await homeFile('skills/relay/sub/.gitignore').writeAsString('edited\n');

    expect(await service.resolver.findDrift(alex, lock.repositories['alexcr97']!), [
      'modified  skills/relay/sub/.gitignore',
    ]);
  });

  test('a worktree home (.git is a file) gets the lock exclusion in the shared git directory', () async {
    final main = await Directory.systemTemp.createTemp('claude_sync_main_');
    addTearDown(() => main.delete(recursive: true));
    await Process.run('git', ['init', '-q'], workingDirectory: main.path);
    await Process.run('git', [
      '-c',
      'user.name=t',
      '-c',
      'user.email=t@t',
      'commit',
      '-q',
      '--allow-empty',
      '-m',
      'init',
    ], workingDirectory: main.path);
    final worktree = '${main.path}-wt';
    await Process.run('git', ['worktree', 'add', '-q', worktree, '-b', 'wt'], workingDirectory: main.path);
    addTearDown(() => Directory(worktree).delete(recursive: true));
    home = ClaudeHome(worktree);

    await serviceFor(FakeGitHubClient(files)).sync(alex, LockFile.empty);

    expect(File('${main.path}/.git/info/exclude').readAsStringSync(), contains('/claude-sync.lock.json'));
  });

  test('gitIgnore in the manifest defaults to true and can be turned off', () async {
    final manifest = ManifestStore(home.manifestPath);
    expect(await manifest.gitIgnoreEnabled(), isTrue);

    await File(home.manifestPath).writeAsString('gitIgnore: false\nrepositories: []\n');
    expect(await manifest.gitIgnoreEnabled(), isFalse);

    await File(home.manifestPath).writeAsString('gitIgnore: maybe\n');
    await expectLater(manifest.gitIgnoreEnabled(), throwsFormatException);
  });
}
