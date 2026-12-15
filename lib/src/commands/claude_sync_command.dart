import 'dart:io';

import 'package:args/command_runner.dart';

import '../claude_home.dart';
import '../errors.dart';
import '../github/github_client.dart';
import '../lock/lock_store.dart';
import '../manifest/manifest_store.dart';
import '../manifest/repository_entry.dart';
import '../sync_service.dart';

/// Shared plumbing for every claude-sync command.
/// The GitHub token from `CLAUDE_SYNC_GITHUB_TOKEN`. Falls back to the generic
/// `GITHUB_TOKEN` with a notice, since that one is often a broad-scope token
/// that public repositories do not need.
String? githubTokenFrom(Map<String, String> environment, StringSink err) {
  final dedicated = environment['CLAUDE_SYNC_GITHUB_TOKEN'];
  if (dedicated != null && dedicated.trim().isNotEmpty) return dedicated;

  final generic = environment['GITHUB_TOKEN'];
  if (generic == null || generic.trim().isEmpty) return null;

  err.writeln(
    'Using GITHUB_TOKEN. Public repositories need no scopes; '
    'prefer a scope-free CLAUDE_SYNC_GITHUB_TOKEN.',
  );
  return generic;
}

abstract class ClaudeSyncCommand extends Command<int> {
  ClaudeHome get home => ClaudeHome.resolve(globalResults?['claude-home'] as String?);
  ManifestStore get manifest => ManifestStore(home.manifestPath);
  LockStore get lockStore => LockStore(home.lockPath);

  /// Runs [body] with a [SyncService] backed by a GitHub client that is
  /// closed afterwards.
  Future<T> withService<T>(Future<T> Function(SyncService service) body) async {
    final client = HttpGitHubClient(token: githubTokenFrom(Platform.environment, stderr));
    try {
      final gitIgnore = await _gitIgnoreEnabled();
      return await body(SyncService(client: client, home: home, out: stdout, err: stderr, gitIgnore: gitIgnore));
    } finally {
      client.close();
    }
  }

  /// The manifest's `gitIgnore` switch. A bad value must not block commands
  /// that do not need it, so it warns and falls back to the default (on).
  Future<bool> _gitIgnoreEnabled() async {
    try {
      return await manifest.gitIgnoreEnabled();
    } on FormatException catch (error) {
      stderr.writeln('warning: ${error.message} Using the default (true).');
      return true;
    }
  }

  /// The manifest entries selected by the optional `[name]` argument.
  Future<List<RepositoryEntry>> selectEntries() async {
    final rest = argResults!.rest;
    if (rest.length > 1) usageException('Expected at most one repository name.');

    final entries = await manifest.load();
    if (rest.isEmpty) return entries;

    final entry = await manifest.find(rest.single);
    if (entry == null) throw ClaudeSyncException('No repository named "${rest.single}" in ${home.manifestPath}.');
    return [entry];
  }

  /// The single required positional argument.
  String requireSingleArgument(String description) {
    final rest = argResults!.rest;
    if (rest.length != 1) usageException('Expected exactly one $description.');
    return rest.single;
  }
}
