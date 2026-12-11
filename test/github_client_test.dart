import 'dart:async';

import 'package:claude_sync/src/commands/claude_sync_command.dart';
import 'package:claude_sync/src/github/github_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  HttpGitHubClient clientFor(MockClient mock) => HttpGitHubClient(
    httpClient: mock,
    requestTimeout: const Duration(milliseconds: 20),
    retryDelay: const Duration(milliseconds: 1),
  );

  test('a stalled request times out, is retried, then fails with a clear message', () async {
    var attempts = 0;
    final client = clientFor(
      MockClient((_) {
        attempts++;
        return Completer<http.Response>().future;
      }),
    );

    await expectLater(
      client.getDefaultBranch('o', 'r'),
      throwsA(isA<GitHubException>().having((e) => e.message, 'message', contains('failed'))),
    );
    expect(attempts, 3);
  });

  test('a request that stalls once succeeds on retry', () async {
    var attempts = 0;
    final client = clientFor(
      MockClient((_) {
        if (++attempts == 1) return Completer<http.Response>().future;
        return Future.value(http.Response('{"default_branch":"main"}', 200));
      }),
    );

    expect(await client.getDefaultBranch('o', 'r'), 'main');
  });

  group('githubTokenFrom', () {
    test('prefers the dedicated variable without a notice', () {
      final err = StringBuffer();

      expect(githubTokenFrom({'CLAUDE_SYNC_GITHUB_TOKEN': 'a', 'GITHUB_TOKEN': 'b'}, err), 'a');
      expect(err.toString(), isEmpty);
    });

    test('falls back to GITHUB_TOKEN with a notice', () {
      final err = StringBuffer();

      expect(githubTokenFrom({'GITHUB_TOKEN': 'b'}, err), 'b');
      expect(err.toString(), contains('CLAUDE_SYNC_GITHUB_TOKEN'));
    });

    test('is null when neither is set', () {
      expect(githubTokenFrom({}, StringBuffer()), isNull);
    });
  });
}
