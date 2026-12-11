import 'dart:io';

import 'package:path/path.dart' as p;

import '../claude_home.dart';
import '../file_system.dart';
import '../github/github_client.dart';
import '../lock/lock_store.dart';
import '../manifest/repository_entry.dart';
import '../errors.dart';
import 'file_filter.dart';
import 'git_blob_sha.dart';

/// The outcome of mirroring one repository.
final class SyncResult {
  const SyncResult({
    required this.commitSha,
    required this.files,
    required this.added,
    required this.modified,
    required this.removed,
  });

  final String commitSha;

  /// Every mirrored file (relative to the repository root folder) → blob SHA.
  final Map<String, String> files;
  final List<String> added;
  final List<String> modified;
  final List<String> removed;
}

/// Mirrors a GitHub repository into `external/<owner>/<repo>`. It knows
/// nothing about rules or skills; activation is the Resolver's job.
final class Downloader {
  const Downloader(this._client, this._home, {this.maxTotalBytes = defaultMaxTotalBytes});

  static const batchSize = 8;

  /// Upper bound for everything one repository selects; a safety net against
  /// a repository that tries to fill the disk.
  static const defaultMaxTotalBytes = 500 * 1024 * 1024;

  final int maxTotalBytes;

  final GitHubClient _client;
  final ClaudeHome _home;

  /// Brings the mirror of [entry] to [commitSha]. Only files whose blob SHA
  /// differs from the local copy are downloaded. Downloads go to a staging
  /// folder first, so a failure leaves the existing mirror untouched.
  Future<SyncResult> sync(RepositoryEntry entry, String commitSha) async {
    final tree = await _client.getTree(entry.owner, entry.repo, commitSha);
    final filter = FileFilter.forEntry(entry);
    final totalBytes = filter.selectedSize(tree);
    if (totalBytes > maxTotalBytes) {
      throw ClaudeSyncException(
        '${entry.name} selects ${totalBytes ~/ (1024 * 1024)} MB, over the ${maxTotalBytes ~/ (1024 * 1024)} MB limit. '
        'Narrow the include/exclude globs in the manifest.',
      );
    }
    final remote = filter.selectTree(tree);
    final mirrorDir = _home.mirrorDir(entry);
    final local = await listFilesRelative(mirrorDir);

    final added = <String>[];
    final modified = <String>[];
    for (final MapEntry(key: path, value: sha) in remote.entries) {
      final localSha = await gitBlobShaOfFile(joinPosix(mirrorDir, path));
      if (localSha == null) {
        added.add(path);
      } else if (localSha != sha) {
        modified.add(path);
      }
    }
    final removed = local.where((path) => !remote.containsKey(path)).toList();

    final stagingDir = _home.stagingDir(entry);
    final toDownload = [...added, ...modified];

    try {
      await _download(entry, commitSha, toDownload, remote, stagingDir);

      for (final path in toDownload) {
        await moveFile(joinPosix(stagingDir, path), joinPosix(mirrorDir, path));
      }
      for (final path in removed) {
        await deletePath(joinPosix(mirrorDir, path));
      }
      await removeEmptyDirectories(mirrorDir);
    } finally {
      await deletePath(stagingDir);
      await removeEmptyDirectories(p.dirname(stagingDir), includeSelf: true);
    }

    return SyncResult(
      commitSha: commitSha,
      files: Map.unmodifiable(remote),
      added: List.unmodifiable(added..sort()),
      modified: List.unmodifiable(modified..sort()),
      removed: List.unmodifiable(removed..sort()),
    );
  }

  /// Mirror files that are missing, modified or not in the lock.
  Future<List<String>> findDrift(RepositoryEntry entry, RepositoryLock lock) async {
    final mirrorDir = _home.mirrorDir(entry);
    final drift = <String>[];

    for (final MapEntry(key: path, value: sha) in lock.files.entries) {
      final localSha = await gitBlobShaOfFile(joinPosix(mirrorDir, path));
      if (localSha == null) {
        drift.add('missing   ${_home.relative(joinPosix(mirrorDir, path))}');
      } else if (localSha != sha) {
        drift.add('modified  ${_home.relative(joinPosix(mirrorDir, path))}');
      }
    }

    for (final path in await listFilesRelative(mirrorDir)) {
      if (!lock.files.containsKey(path)) drift.add('untracked ${_home.relative(joinPosix(mirrorDir, path))}');
    }

    return drift..sort();
  }

  /// Downloads [paths] into [stagingDir] in parallel batches, verifying each
  /// file's blob SHA against the tree.
  Future<void> _download(
    RepositoryEntry entry,
    String commitSha,
    List<String> paths,
    Map<String, String> expectedShas,
    String stagingDir,
  ) async {
    for (var offset = 0; offset < paths.length; offset += batchSize) {
      await Future.wait(
        paths.skip(offset).take(batchSize).map((path) async {
          final repositoryPath = entry.root.isEmpty ? path : '${entry.root}/$path';
          final bytes = await _client.downloadRaw(entry.owner, entry.repo, commitSha, repositoryPath);

          if (gitBlobSha(bytes) != expectedShas[path]) {
            throw ClaudeSyncException('Downloaded $repositoryPath does not match its blob SHA ${expectedShas[path]}.');
          }

          final target = File(joinPosix(stagingDir, path));
          await target.parent.create(recursive: true);
          await target.writeAsBytes(bytes);
        }),
      );
    }
  }
}
