import 'dart:io';

import 'claude_sync_command.dart';

final class ResolveCommand extends ClaudeSyncCommand {
  ResolveCommand() {
    argParser.addFlag('force', negatable: false, help: 'Overwrite skill folders that claude-sync does not manage.');
  }

  @override
  String get name => 'resolve';

  @override
  String get description => 'Re-activate already-downloaded repositories (or one) without touching the network.';

  @override
  String get invocation => 'claude-sync resolve [name] [--force]';

  @override
  Future<int> run() async {
    final entries = await selectEntries();
    final force = argResults!['force'] as bool;

    return withService((service) async {
      var lock = await lockStore.load();
      var failures = 0;

      for (final entry in entries) {
        if (!lock.repositories.containsKey(entry.name)) {
          stderr.writeln('${entry.name}: not downloaded yet; run `claude-sync update ${entry.name}`');
          failures++;
          continue;
        }

        final drift = await service.downloader.findDrift(entry, lock.repositories[entry.name]!);
        if (drift.isNotEmpty) {
          stderr.writeln(
            '${entry.name}: the mirror no longer matches the lock (${drift.length} file(s)), so it was not activated. '
            'Review it with `claude-sync diff ${entry.name}`, then run `claude-sync update ${entry.name}`.',
          );
          failures++;
          continue;
        }

        stdout.writeln(entry.name);
        lock = await service.activate(entry, lock, force: force);
        await lockStore.save(lock);
      }

      return failures == 0 ? 0 : 1;
    });
  }
}
