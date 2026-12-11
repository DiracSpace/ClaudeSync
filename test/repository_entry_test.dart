import 'package:claude_sync/src/manifest/repository_entry.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('GitHubRepositoryRef.parse', () {
    for (final url in [
      'https://github.com/AlexCR97/.claude',
      'https://github.com/AlexCR97/.claude/',
      'https://github.com/AlexCR97/.claude.git',
      'https://www.github.com/AlexCR97/.claude/tree/main',
    ]) {
      test(url, () {
        final ref = GitHubRepositoryRef.parse(url);
        expect(ref.owner, 'AlexCR97');
        expect(ref.repo, '.claude');
      });
    }

    test('rejects non-GitHub hosts and incomplete URLs', () {
      expect(() => GitHubRepositoryRef.parse('https://gitlab.com/a/b'), throwsFormatException);
      expect(() => GitHubRepositoryRef.parse('https://github.com/AlexCR97'), throwsFormatException);
      expect(() => GitHubRepositoryRef.parse('not a url'), throwsFormatException);
      expect(() => GitHubRepositoryRef.parse('https://github.com/../x'), throwsFormatException);
      expect(() => GitHubRepositoryRef.parse('https://github.com/a/..'), throwsFormatException);
      expect(() => GitHubRepositoryRef.parse('https://github.com/a%5Cb/c'), throwsFormatException);
    });
  });

  test('an empty pin in the manifest means no pin', () {
    final entry = RepositoryEntry.fromYaml(
      loadYaml("name: a\nurl: https://github.com/o/r\nbranch: main\npin: ''\n") as YamlMap,
    );

    expect(entry.pin, isNull);
  });

  group('normalizeName', () {
    test('lowercases', () => expect(RepositoryEntry.normalizeName('AlexCR97'), 'alexcr97'));
    test('rejects unsafe folder names', () {
      expect(() => RepositoryEntry.normalizeName('../x'), throwsFormatException);
      expect(() => RepositoryEntry.normalizeName(''), throwsFormatException);
    });
  });
}
