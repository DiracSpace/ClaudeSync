import 'dart:io';

import '../format.dart';
import 'claude_sync_command.dart';

final class ListCommand extends ClaudeSyncCommand {
  @override
  String get name => 'list';

  @override
  String get description => 'List the repositories in the manifest and their sync state.';

  @override
  Future<int> run() async {
    final entries = await manifest.load();
    if (entries.isEmpty) {
      stdout.writeln('No repositories in ${home.manifestPath}. Add one with: claude-sync add <github-url>');
      return 0;
    }

    final lock = await lockStore.load();
    final rows = [
      ['NAME', 'BRANCH', 'COMMIT', 'SYNCED', 'FILES', 'RULES', 'SKILLS', 'ACTIVE', 'URL'],
      for (final entry in entries)
        if (lock.repositories[entry.name] case final repositoryLock?)
          [
            entry.name,
            entry.branch,
            shortSha(repositoryLock.commitSha),
            formatTimestamp(repositoryLock.syncedAt),
            '${repositoryLock.files.length}',
            '${repositoryLock.activated.where((path) => path.startsWith('rules/')).length}',
            '${repositoryLock.activated.where((path) => path.startsWith('skills/')).length}',
            entry.activate ? 'yes' : 'no',
            entry.url,
          ]
        else
          [entry.name, entry.branch, '-', 'never', '0', '0', '0', entry.activate ? 'yes' : 'no', entry.url],
    ];

    final widths = [
      for (var column = 0; column < rows.first.length; column++)
        rows.map((row) => row[column].length).reduce((a, b) => a > b ? a : b),
    ];

    for (final row in rows) {
      stdout.writeln(
        [
          for (var column = 0; column < row.length; column++) row[column].padRight(widths[column]),
        ].join('  ').trimRight(),
      );
    }

    return 0;
  }
}
