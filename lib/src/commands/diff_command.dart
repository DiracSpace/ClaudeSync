import 'dart:io';

import '../downloader/file_filter.dart';
import '../errors.dart';
import '../format.dart';
import 'claude_sync_command.dart';

final class DiffCommand extends ClaudeSyncCommand {
  @override
  String get name => 'diff';

  @override
  String get description =>
      'Show what an update would change (remote A/M/D) and any local drift. Exits 1 when not up to date.';

  @override
  String get invocation => 'claude-sync diff <name>';

  @override
  Future<int> run() async {
    final name = requireSingleArgument('repository name');
    final entry = await manifest.find(name);
    if (entry == null) throw ClaudeSyncException('No repository named "$name" in ${home.manifestPath}.');

    final repositoryLock = (await lockStore.load()).repositories[entry.name];

    return withService((service) async {
      final client = service.client;
      final commitSha = await service.resolveCommit(entry);
      final locked = repositoryLock?.files ?? const <String, String>{};
      final remoteChanges = <String>[];

      if (repositoryLock?.commitSha != commitSha) {
        final remote = FileFilter.forEntry(entry).selectTree(await client.getTree(entry.owner, entry.repo, commitSha));
        for (final MapEntry(key: path, value: sha) in remote.entries) {
          if (!locked.containsKey(path)) {
            remoteChanges.add('A  $path');
          } else if (locked[path] != sha) {
            remoteChanges.add('M  $path');
          }
        }
        for (final path in locked.keys) {
          if (!remote.containsKey(path)) remoteChanges.add('D  $path');
        }
        remoteChanges.sort((a, b) => a.substring(3).compareTo(b.substring(3)));
      }

      final drift = repositoryLock == null
          ? const <String>[]
          : [
              ...await service.downloader.findDrift(entry, repositoryLock),
              if (entry.activate) ...await service.resolver.findDrift(entry, repositoryLock),
            ];

      stdout.writeln('${entry.name} (${entry.url}, ${entry.pin == null ? 'branch ${entry.branch}' : 'pinned'})');
      stdout.writeln(
        '  locked: ${repositoryLock == null ? 'never synced' : shortSha(repositoryLock.commitSha)}'
        '   remote: ${shortSha(commitSha)}',
      );

      if (remoteChanges.isEmpty && drift.isEmpty) {
        stdout.writeln('Up to date.');
        return 0;
      }

      if (remoteChanges.isNotEmpty) {
        stdout.writeln('\nRemote changes (${remoteChanges.length}):');
        for (final line in remoteChanges) {
          stdout.writeln('  $line');
        }
      }
      if (drift.isNotEmpty) {
        stdout.writeln('\nLocal drift (${drift.length}):');
        for (final line in drift) {
          stdout.writeln('  $line');
        }
      }
      stdout.writeln('\nRun `claude-sync update ${entry.name}` to apply.');
      return 1;
    });
  }
}
