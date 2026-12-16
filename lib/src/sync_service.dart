import 'package:path/path.dart' as p;

import 'claude_home.dart';
import 'downloader/downloader.dart';
import 'errors.dart';
import 'file_system.dart';
import 'format.dart';
import 'git_ignore.dart';
import 'github/github_client.dart';
import 'lock/lock_store.dart';
import 'manifest/repository_entry.dart';
import 'resolver/resolver.dart';

/// The commit a repository should be at: [pin], or the tip of [branch].
Future<String> resolveCommitSha(
  GitHubClient client,
  String owner,
  String repo, {
  String? pin,
  required String branch,
}) async => pin ?? await client.getCommitSha(owner, repo, branch);

/// Orchestrates the two layers — [Downloader] then [Resolver] — and reports
/// progress. Every method takes the current [LockFile] and returns the
/// updated one; saving it is left to the caller.
final class SyncService {
  SyncService({
    required GitHubClient client,
    required ClaudeHome home,
    required StringSink out,
    required StringSink err,
    bool gitIgnore = true,
  }) : this._(client, home, out, err, GitIgnore(home, enabled: gitIgnore));

  SyncService._(this._client, this._home, this._out, this._err, this._gitIgnore)
    : _downloader = Downloader(_client, _home),
      _resolver = Resolver(_home, _gitIgnore);

  final GitHubClient _client;
  final ClaudeHome _home;
  final GitIgnore _gitIgnore;
  final Downloader _downloader;
  final Resolver _resolver;
  final StringSink _out;
  final StringSink _err;

  GitHubClient get client => _client;
  Downloader get downloader => _downloader;
  Resolver get resolver => _resolver;

  /// The commit [entry] should be at: its pin, or the tip of its branch.
  Future<String> resolveCommit(RepositoryEntry entry) async =>
      resolveCommitSha(_client, entry.owner, entry.repo, pin: entry.pin, branch: entry.branch);

  /// Downloads [entry] if the remote branch moved or the mirror drifted, then
  /// activates it.
  Future<LockFile> sync(RepositoryEntry entry, LockFile lock, {bool force = false}) async {
    final previous = lock.repositories[entry.name];
    await _gitIgnore.markExternal();
    final commitSha = await resolveCommit(entry);
    final drift = previous == null ? const <String>[] : await _downloader.findDrift(entry, previous);

    var updated = lock;

    if (previous != null && previous.commitSha == commitSha && drift.isEmpty) {
      _out.writeln('${entry.name}: up to date at ${shortSha(commitSha)}');
    } else {
      final result = await _downloader.sync(entry, commitSha);
      final now = DateTime.now().toUtc();
      final history = [
        ...?previous?.history,
        if (previous?.commitSha != commitSha ||
            result.added.isNotEmpty ||
            result.modified.isNotEmpty ||
            result.removed.isNotEmpty)
          SyncHistoryEntry(
            from: previous?.commitSha,
            to: commitSha,
            at: now,
            added: result.added.length,
            modified: result.modified.length,
            removed: result.removed.length,
          ),
      ];

      updated = lock.withRepository(
        entry.name,
        RepositoryLock(
          mirror: _home.relative(_home.mirrorDir(entry)),
          commitSha: commitSha,
          syncedAt: now,
          files: result.files,
          activated: previous?.activated ?? const [],
          history: List.unmodifiable(history),
        ),
      );

      final from = switch (previous?.commitSha) {
        null => '',
        final sha when sha == commitSha => 'repaired at ',
        final sha => '${shortSha(sha)} → ',
      };
      _out.writeln(
        '${entry.name}: $from${shortSha(commitSha)} '
        '(+${result.added.length} ~${result.modified.length} -${result.removed.length}, ${result.files.length} files)',
      );
    }

    return activate(entry, updated, force: force);
  }

  /// Runs only the Resolver for [entry], from what is already mirrored.
  Future<LockFile> activate(RepositoryEntry entry, LockFile lock, {bool force = false}) async {
    await _gitIgnore.markExternal();
    await _gitIgnore.excludeLockFile();
    final result = await _resolver.resolve(entry, lock, force: force);

    if (!entry.activate) {
      _out.writeln('  activation disabled; ${result.removed.length} activated path(s) removed');
      return result.lock;
    }

    final rules = result.activated.where((path) => path.startsWith('rules/')).length;
    final skills = result.activated.where((path) => path.startsWith('skills/')).length;
    _out.writeln('  activated $rules rule(s) and $skills skill folder(s)');

    for (final path in result.removed) {
      _out.writeln('  removed $path');
    }
    for (final conflict in result.conflicts) {
      _err.writeln('  warning: $conflict');
    }

    return result.lock;
  }

  /// Deactivates repository [name], deletes its mirror unless [keepFiles],
  /// and drops it from the lock.
  Future<LockFile> remove(String name, LockFile lock, {bool keepFiles = false}) async {
    final repositoryLock = lock.repositories[name];
    if (repositoryLock == null) return lock;

    final removed = await _resolver.deactivate(name, repositoryLock);
    _out.writeln('$name: ${removed.length} activated path(s) removed');

    if (!keepFiles) {
      await deleteMirror(_home.resolve(repositoryLock.mirror));
      _out.writeln('$name: deleted ${repositoryLock.mirror}');
    }

    return lock.withoutRepository(name);
  }

  /// Deletes a mirror folder and its owner folder if that ends up empty.
  Future<void> deleteMirror(String mirrorDir) async {
    if (!p.isWithin(_home.externalDir, mirrorDir)) {
      throw ClaudeSyncException('Refusing to delete "$mirrorDir": it is outside ${_home.externalDir}.');
    }

    await deletePath(mirrorDir);
    await removeEmptyDirectories(p.dirname(mirrorDir), includeSelf: true);
    await _gitIgnore.removeMarkerIfAlone(_home.externalDir);
  }
}
