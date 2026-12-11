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
abstract class ClaudeSyncCommand extends Command<int> {
  ClaudeHome get home => ClaudeHome.resolve(globalResults?['claude-home'] as String?);
  ManifestStore get manifest => ManifestStore(home.manifestPath);
  LockStore get lockStore => LockStore(home.lockPath);

  /// Runs [body] with a [SyncService] backed by a GitHub client that is
  /// closed afterwards.
  Future<T> withService<T>(Future<T> Function(SyncService service) body) async {
    final client = HttpGitHubClient(token: Platform.environment['GITHUB_TOKEN']);
    try {
      return await body(SyncService(client: client, home: home, out: stdout, err: stderr));
    } finally {
      client.close();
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
