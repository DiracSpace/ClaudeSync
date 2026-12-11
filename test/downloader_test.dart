import 'dart:io';

import 'package:claude_sync/src/claude_home.dart';
import 'package:claude_sync/src/downloader/downloader.dart';
import 'package:claude_sync/src/github/github_client.dart';
import 'package:claude_sync/src/manifest/repository_entry.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fake_github_client.dart';

const entry = RepositoryEntry(
  name: 'alexcr97',
  owner: 'AlexCR97',
  repo: '.claude',
  branch: 'main',
  root: '',
  activate: true,
  include: RepositoryEntry.defaultInclude,
  exclude: RepositoryEntry.defaultExclude,
);

void main() {
  late Directory temp;
  late ClaudeHome home;
  late FakeGitHubClient client;
  late Downloader downloader;

  String mirrorFile(String path) => p.joinAll([home.mirrorDir(entry), ...path.split('/')]);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('claude_sync_downloader_');
    home = ClaudeHome(temp.path);
    client = FakeGitHubClient({
      'CLAUDE.md': 'global',
      'rules/a.md': 'rule a',
      'skills/one/SKILL.md': 'skill one',
      'skills/one/__pycache__/x.pyc': 'bytecode',
    });
    downloader = Downloader(client, home);
  });
  tearDown(() => temp.delete(recursive: true));

  test('first sync mirrors only the selected files', () async {
    final result = await downloader.sync(entry, client.commitSha);

    expect(result.added, ['rules/a.md', 'skills/one/SKILL.md']);
    expect(await File(mirrorFile('rules/a.md')).readAsString(), 'rule a');
    expect(File(mirrorFile('CLAUDE.md')).existsSync(), isFalse);
    expect(File(mirrorFile('skills/one/__pycache__/x.pyc')).existsSync(), isFalse);
    expect(Directory(p.join(home.externalDir, '.staging')).existsSync(), isFalse);
  });

  test('incremental sync downloads only changed files and deletes removed ones', () async {
    await downloader.sync(entry, client.commitSha);
    client.downloaded.clear();

    client.setFiles({'rules/a.md': 'rule a v2', 'rules/b.md': 'rule b'});
    final result = await downloader.sync(entry, client.commitSha);

    expect(client.downloaded, unorderedEquals(['rules/a.md', 'rules/b.md']));
    expect(result.added, ['rules/b.md']);
    expect(result.modified, ['rules/a.md']);
    expect(result.removed, ['skills/one/SKILL.md']);
    expect(Directory(p.join(home.mirrorDir(entry), 'skills')).existsSync(), isFalse);
  });

  test('a failed download leaves the existing mirror untouched', () async {
    await downloader.sync(entry, client.commitSha);

    client.setFiles({'rules/a.md': 'rule a v2', 'rules/b.md': 'rule b', 'skills/one/SKILL.md': 'skill one'});
    client.failOn.add('rules/b.md');

    await expectLater(downloader.sync(entry, client.commitSha), throwsA(isA<GitHubException>()));
    expect(await File(mirrorFile('rules/a.md')).readAsString(), 'rule a');
    expect(File(mirrorFile('rules/b.md')).existsSync(), isFalse);
    expect(Directory(p.join(home.externalDir, '.staging')).existsSync(), isFalse);
  });

  test('a nested root is stripped from mirror paths', () async {
    client.setFiles({'.claude/rules/a.md': 'nested', 'src/main.dart': 'code'});
    const nested = RepositoryEntry(
      name: 'nested',
      owner: 'someone',
      repo: 'project',
      branch: 'main',
      root: '.claude',
      activate: true,
      include: RepositoryEntry.defaultInclude,
      exclude: RepositoryEntry.defaultExclude,
    );

    final result = await Downloader(client, home).sync(nested, client.commitSha);

    expect(result.files.keys, ['rules/a.md']);
    expect(File(p.join(home.mirrorDir(nested), 'rules', 'a.md')).existsSync(), isTrue);
  });
}
