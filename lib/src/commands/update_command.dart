import 'dart:io';

import 'claude_sync_command.dart';

final class UpdateCommand extends ClaudeSyncCommand {
  UpdateCommand() {
    argParser.addFlag('force', negatable: false, help: 'Overwrite skill folders that claude-sync does not manage.');
  }

  @override
  String get name => 'update';

  @override
  String get description => 'Download the latest commit of every repository (or one) and activate it.';

  @override
  String get invocation => 'claude-sync update [name] [--force]';

  @override
  Future<int> run() async {
    final entries = await selectEntries();
    final force = argResults!['force'] as bool;

    return withService((service) async {
      var lock = await lockStore.load();

      // Repositories deleted from the manifest by hand are cleaned up on a full update.
      if (argResults!.rest.isEmpty) {
        final names = entries.map((entry) => entry.name).toSet();
        for (final orphan in lock.repositories.keys.where((name) => !names.contains(name)).toList()) {
          stdout.writeln('$orphan: no longer in the manifest');
          lock = await service.remove(orphan, lock);
          await lockStore.save(lock);
        }
      }

      if (entries.isEmpty) {
        stdout.writeln('No repositories in ${home.manifestPath}. Add one with: claude-sync add <github-url>');
        return 0;
      }

      var failures = 0;
      for (final entry in entries) {
        try {
          lock = await service.sync(entry, lock, force: force);
          await lockStore.save(lock);
        } on Exception catch (error) {
          stderr.writeln('${entry.name}: failed: $error');
          failures++;
        }
      }

      return failures == 0 ? 0 : 1;
    });
  }
}
