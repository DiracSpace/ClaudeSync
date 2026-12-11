import 'dart:io';

import '../errors.dart';
import 'claude_sync_command.dart';

final class RemoveCommand extends ClaudeSyncCommand {
  RemoveCommand() {
    argParser.addFlag('keep-files', negatable: false, help: 'Keep the downloaded mirror under external/.');
  }

  @override
  String get name => 'remove';

  @override
  String get description => 'Deactivate a repository, delete its mirror and drop it from the manifest.';

  @override
  String get invocation => 'claude-sync remove <name> [--keep-files]';

  @override
  Future<int> run() async {
    final name = requireSingleArgument('repository name').toLowerCase();
    final keepFiles = argResults!['keep-files'] as bool;
    final entry = await manifest.find(name);
    final lock = await lockStore.load();

    if (entry == null && !lock.repositories.containsKey(name)) {
      throw ClaudeSyncException('No repository named "$name" in ${home.manifestPath}.');
    }

    return withService((service) async {
      if (lock.repositories.containsKey(name)) {
        await lockStore.save(await service.remove(name, lock, keepFiles: keepFiles));
      } else if (entry != null && !keepFiles) {
        // Added but never synced successfully: a partial mirror may still exist.
        await service.deleteMirror(home.mirrorDir(entry));
      }

      if (entry != null) await manifest.remove(name);
      stdout.writeln('Removed "$name".');
      return 0;
    });
  }
}
