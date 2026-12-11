import 'dart:io';

import '../errors.dart';
import '../format.dart';
import '../manifest/repository_entry.dart';
import 'claude_sync_command.dart';

final class PinCommand extends ClaudeSyncCommand {
  PinCommand() {
    argParser.addFlag('unpin', negatable: false, help: 'Follow the branch again instead of a pinned commit.');
  }

  @override
  String get name => 'pin';

  @override
  String get description =>
      'Pin a repository to a commit so updates never move. Defaults to the commit it is synced at.';

  @override
  String get invocation => 'claude-sync pin <name> [commit-sha] | claude-sync pin <name> --unpin';

  @override
  Future<int> run() async {
    final rest = argResults!.rest;
    if (rest.isEmpty || rest.length > 2) usageException('Expected a repository name and optionally a commit SHA.');

    final entry = await manifest.find(rest.first);
    if (entry == null) throw ClaudeSyncException('No repository named "${rest.first}" in ${home.manifestPath}.');

    if (argResults!['unpin'] as bool) {
      await manifest.setPin(entry.name, null);
      stdout.writeln('${entry.name}: unpinned; it follows ${entry.branch} again.');
      return 0;
    }

    final sha = rest.length == 2
        ? RepositoryEntry.normalizePin(rest[1])
        : (await lockStore.load()).repositories[entry.name]?.commitSha;
    if (sha == null) {
      throw ClaudeSyncException('${entry.name} has not been synced yet; pass the commit SHA to pin.');
    }

    await manifest.setPin(entry.name, sha);
    stdout.writeln(
      '${entry.name}: pinned to ${shortSha(sha)}. Review a new commit with `claude-sync diff`, then re-pin.',
    );
    return 0;
  }
}
