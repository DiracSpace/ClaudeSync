import 'package:claude_sync/src/downloader/file_filter.dart';
import 'package:claude_sync/src/errors.dart';
import 'package:claude_sync/src/github/github_client.dart';
import 'package:claude_sync/src/manifest/repository_entry.dart';
import 'package:test/test.dart';

TreeEntry blob(String path) => TreeEntry(path: path, mode: '100644', type: 'blob', sha: 'sha-$path');
TreeEntry tree(String path) => TreeEntry(path: path, mode: '040000', type: 'tree', sha: 'tree');

void main() {
  final defaults = FileFilter(
    root: '',
    include: RepositoryEntry.defaultInclude,
    exclude: RepositoryEntry.defaultExclude,
  );

  test('includes rules, skills and docs at any depth', () {
    expect(defaults.select('rules/solid.md'), 'rules/solid.md');
    expect(defaults.select('skills/ticket-common/ticketlib/core.py'), 'skills/ticket-common/ticketlib/core.py');
    expect(defaults.select('docs/agents/domain.md'), 'docs/agents/domain.md');
  });

  test('skips everything else, including CLAUDE.md', () {
    expect(defaults.select('CLAUDE.md'), isNull);
    expect(defaults.select('.claude/CLAUDE.md'), isNull);
    expect(defaults.select('.gitignore'), isNull);
  });

  test('excludes settings files and Python bytecode', () {
    expect(defaults.select('skills/x/settings.json'), isNull);
    expect(defaults.select('skills/x/settings.local.json'), isNull);
    expect(defaults.select('skills/ticket-common/__pycache__/core.cpython-312.pyc'), isNull);
    expect(defaults.select('skills/ticket-common/ticketlib/x.pyc'), isNull);
  });

  test('strips a nested root and ignores files outside it', () {
    final nested = FileFilter(root: '.claude', include: ['rules/**', 'skills/**'], exclude: ['**/settings.json']);
    expect(nested.select('.claude/rules/a.md'), 'rules/a.md');
    expect(nested.select('rules/a.md'), isNull);
    expect(nested.select('.claude/settings.json'), isNull);
  });

  test('selectTree keeps regular files only', () {
    final selected = defaults.selectTree([
      tree('rules'),
      blob('rules/a.md'),
      const TreeEntry(path: 'rules/link.md', mode: '120000', type: 'blob', sha: 'link'),
      const TreeEntry(path: 'skills/sub', mode: '160000', type: 'commit', sha: 'module'),
    ]);
    expect(selected, {'rules/a.md': 'sha-rules/a.md'});
  });

  group('detectRoot', () {
    test('prefers the repository root', () {
      expect(detectRoot([tree('rules'), tree('.claude'), blob('.claude/CLAUDE.md')]), '');
    });
    test('falls back to .claude/', () {
      expect(detectRoot([tree('src'), tree('.claude'), tree('.claude/skills')]), '.claude');
    });
    test('fails when neither exists', () {
      expect(() => detectRoot([tree('src')]), throwsA(isA<ClaudeSyncException>()));
    });
  });

  group('selectTree path safety', () {
    for (final path in [
      r'rules/..\..\evil.md',
      'rules/a:stream.md',
      'rules/../rules/x.md',
      'rules/con.md',
      'rules/aux.txt.md',
      'rules/trailing.',
      'rules/bad\x01.md',
    ]) {
      test('rejects "$path"', () {
        expect(() => defaults.selectTree([blob(path)]), throwsA(isA<ClaudeSyncException>()));
      });
    }

    test('does not echo control characters from the path', () {
      expect(
        () => defaults.selectTree([blob('rules/\x1b[2Jx.md')]),
        throwsA(isA<ClaudeSyncException>().having((e) => e.message, 'message', isNot(contains('\x1b')))),
      );
    });

    test('ignores unsafe paths that are not selected', () {
      expect(defaults.selectTree([blob(r'other\..\x'), blob('rules/ok.md')]), {'rules/ok.md': 'sha-rules/ok.md'});
    });
  });
}
