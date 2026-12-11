import 'dart:convert';

import 'package:claude_sync/src/downloader/git_blob_sha.dart';
import 'package:claude_sync/src/github/github_client.dart';

/// In-memory [GitHubClient]: one branch whose files can be changed between syncs.
final class FakeGitHubClient implements GitHubClient {
  FakeGitHubClient(Map<String, String> files) {
    setFiles(files);
  }

  final downloaded = <String>[];
  final failOn = <String>{};

  late Map<String, List<int>> _files;
  var _commit = 0;

  String get commitSha => _commit.toRadixString(16).padLeft(40, '0');

  /// Replaces the branch contents and moves it to a new commit.
  void setFiles(Map<String, String> files) {
    _files = {for (final MapEntry(:key, :value) in files.entries) key: utf8.encode(value)};
    _commit++;
  }

  @override
  Future<String> getDefaultBranch(String owner, String repo) async => 'main';

  @override
  Future<String> getCommitSha(String owner, String repo, String ref) async => commitSha;

  @override
  Future<List<TreeEntry>> getTree(String owner, String repo, String treeIsh) async {
    final directories = {
      for (final path in _files.keys)
        for (var i = path.indexOf('/'); i > 0; i = path.indexOf('/', i + 1)) path.substring(0, i),
    };
    return [
      for (final directory in directories) TreeEntry(path: directory, mode: '040000', type: 'tree', sha: 'tree'),
      for (final MapEntry(:key, :value) in _files.entries)
        TreeEntry(path: key, mode: '100644', type: 'blob', sha: gitBlobSha(value), size: value.length),
    ];
  }

  @override
  Future<List<int>> downloadRaw(String owner, String repo, String commitSha, String path) async {
    if (failOn.contains(path)) throw const GitHubException('simulated failure');
    downloaded.add(path);
    return _files[path]!;
  }

  @override
  void close() {}
}
