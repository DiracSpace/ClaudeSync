import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A failed GitHub request.
final class GitHubException implements Exception {
  const GitHubException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// One entry of a recursive Git tree.
final class TreeEntry {
  const TreeEntry({required this.path, required this.mode, required this.type, required this.sha, this.size = 0});

  final String path;
  final String mode;

  /// `blob`, `tree` or `commit` (a submodule).
  final String type;
  final String sha;

  /// Blob size in bytes; 0 for trees and submodules.
  final int size;

  /// Regular file (not a directory, submodule or symlink).
  bool get isFile => type == 'blob' && mode != '120000';
}

/// The GitHub operations claude-sync needs. An interface so tests can swap in
/// an in-memory fake.
abstract interface class GitHubClient {
  Future<String> getDefaultBranch(String owner, String repo);

  /// Resolves a branch, tag or SHA to a commit SHA.
  Future<String> getCommitSha(String owner, String repo, String ref);

  /// The full recursive tree for [treeIsh] (a commit SHA or branch).
  Future<List<TreeEntry>> getTree(String owner, String repo, String treeIsh);

  /// Raw bytes of [path] at [commitSha].
  Future<List<int>> downloadRaw(String owner, String repo, String commitSha, String path);

  void close();
}

/// [GitHubClient] over the REST API (metadata) and raw.githubusercontent.com
/// (file contents). Sends the token as a bearer token when provided.
///
/// https://docs.github.com/en/rest/git/trees
/// https://docs.github.com/en/rest/commits/commits
final class HttpGitHubClient implements GitHubClient {
  HttpGitHubClient({
    String? token,
    http.Client? httpClient,
    this.requestTimeout = const Duration(seconds: 30),
    this.retryDelay = const Duration(seconds: 1),
  }) : _token = (token?.trim().isEmpty ?? true) ? null : token!.trim(),
       _http = httpClient ?? http.Client();

  static const _maxAttempts = 3;

  /// Per attempt, so a stalled connection is retried instead of hanging forever.
  final Duration requestTimeout;

  /// Base wait between attempts; attempt N waits N times this.
  final Duration retryDelay;

  final String? _token;
  final http.Client _http;

  @override
  Future<String> getDefaultBranch(String owner, String repo) async {
    final json = await _getJson(Uri.https('api.github.com', '/repos/$owner/$repo'));
    return json['default_branch'] as String;
  }

  @override
  Future<String> getCommitSha(String owner, String repo, String ref) async {
    final json = await _getJson(Uri.https('api.github.com', '/repos/$owner/$repo/commits/$ref'));
    return json['sha'] as String;
  }

  @override
  Future<List<TreeEntry>> getTree(String owner, String repo, String treeIsh) async {
    final json = await _getJson(
      Uri.https('api.github.com', '/repos/$owner/$repo/git/trees/$treeIsh', {'recursive': '1'}),
    );

    if (json['truncated'] == true) {
      throw GitHubException('The tree of $owner/$repo is too large for one request (over 100,000 entries or 7 MB).');
    }

    return [
      for (final item in json['tree'] as List<dynamic>)
        TreeEntry(
          path: item['path'] as String,
          mode: item['mode'] as String,
          type: item['type'] as String,
          sha: item['sha'] as String,
          size: item['size'] as int? ?? 0,
        ),
    ];
  }

  @override
  Future<List<int>> downloadRaw(String owner, String repo, String commitSha, String path) async {
    final response = await _get(Uri.https('raw.githubusercontent.com', '/$owner/$repo/$commitSha/$path'), isApi: false);
    return response.bodyBytes;
  }

  @override
  void close() => _http.close();

  Future<Map<String, dynamic>> _getJson(Uri uri) async =>
      jsonDecode((await _get(uri, isApi: true)).body) as Map<String, dynamic>;

  /// GET with retries on 5xx, 429 and network errors.
  Future<http.Response> _get(Uri uri, {required bool isApi}) async {
    for (var attempt = 1; ; attempt++) {
      final http.Response response;

      try {
        response = await _http.get(uri, headers: _headers(isApi)).timeout(requestTimeout);
      } on Exception catch (error) {
        if (error is! SocketException && error is! http.ClientException && error is! TimeoutException) rethrow;
        if (attempt >= _maxAttempts) throw GitHubException('GET $uri failed: $error');
        await Future<void>.delayed(retryDelay * attempt);
        continue;
      }

      if (response.statusCode == 200) return response;
      if (_isRateLimited(response)) throw GitHubException(_rateLimitMessage(response), statusCode: response.statusCode);
      if (response.statusCode == 404) throw GitHubException('Not found: $uri', statusCode: 404);

      final retryable = response.statusCode >= 500 || response.statusCode == 429;
      if (!retryable || attempt >= _maxAttempts) {
        throw GitHubException(
          'GET $uri failed with ${response.statusCode}: ${_brief(response.body)}',
          statusCode: response.statusCode,
        );
      }

      await Future<void>.delayed(retryDelay * attempt);
    }
  }

  Map<String, String> _headers(bool isApi) => {
    'User-Agent': 'claude-sync',
    if (isApi) 'Accept': 'application/vnd.github+json',
    if (isApi) 'X-GitHub-Api-Version': '2022-11-28',
    if (isApi && _token != null) 'Authorization': 'Bearer $_token',
  };

  static bool _isRateLimited(http.Response response) =>
      (response.statusCode == 403 || response.statusCode == 429) && response.headers['x-ratelimit-remaining'] == '0';

  static String _rateLimitMessage(http.Response response) {
    final reset = int.tryParse(response.headers['x-ratelimit-reset'] ?? '');
    final resetAt = reset == null ? 'later' : 'at ${DateTime.fromMillisecondsSinceEpoch(reset * 1000)}';
    return 'GitHub API rate limit exceeded; it resets $resetAt. Set CLAUDE_SYNC_GITHUB_TOKEN to raise the limit to 5,000 requests per hour.';
  }

  static String _brief(String body) => body.length <= 200 ? body : '${body.substring(0, 200)}…';
}
