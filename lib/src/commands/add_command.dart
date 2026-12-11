import 'dart:io';

import '../downloader/file_filter.dart';
import '../errors.dart';
import '../manifest/repository_entry.dart';
import '../sync_service.dart';
import 'claude_sync_command.dart';

final class AddCommand extends ClaudeSyncCommand {
  AddCommand() {
    argParser
      ..addOption('name', help: 'Unique name for the repository. Defaults to the lowercased owner.')
      ..addOption('branch', help: "Branch to track. Defaults to the repository's default branch.")
      ..addOption(
        'root',
        help: 'Folder inside the repository holding rules/ and skills/. Auto-detected ("" or ".claude").',
      )
      ..addMultiOption(
        'include',
        splitCommas: false,
        help: 'Glob of files to download, relative to root. Default: ${RepositoryEntry.defaultInclude.join(', ')}',
      )
      ..addMultiOption(
        'exclude',
        splitCommas: false,
        help: 'Glob of files to skip, relative to root. Default: ${RepositoryEntry.defaultExclude.join(', ')}',
      )
      ..addOption('pin', help: 'Full commit SHA to stay on instead of following the branch.')
      ..addFlag('activate', defaultsTo: true, help: 'Activate rules and skills after downloading.')
      ..addFlag('force', negatable: false, help: 'Overwrite skill folders that claude-sync does not manage.');
  }

  @override
  String get name => 'add';

  @override
  String get description => 'Add a GitHub repository to the manifest, download it and activate it.';

  @override
  String get invocation => 'claude-sync add <github-url> [options]';

  @override
  Future<int> run() async {
    final args = argResults!;
    final ref = GitHubRepositoryRef.parse(requireSingleArgument('repository URL'));
    final name = RepositoryEntry.normalizeName(args['name'] as String? ?? ref.owner);

    if (await manifest.find(name) != null) {
      throw ClaudeSyncException('A repository named "$name" is already in the manifest; pass --name to pick another.');
    }

    return withService((service) async {
      final client = service.client;
      final pin = args['pin'] == null ? null : RepositoryEntry.normalizePin(args['pin'] as String);
      final branch = args['branch'] as String? ?? await client.getDefaultBranch(ref.owner, ref.repo);
      final root =
          args['root'] as String? ??
          detectRoot(
            await client.getTree(
              ref.owner,
              ref.repo,
              await resolveCommitSha(client, ref.owner, ref.repo, pin: pin, branch: branch),
            ),
          );
      final include = args['include'] as List<String>;
      final exclude = args['exclude'] as List<String>;

      final entry = RepositoryEntry(
        name: name,
        owner: ref.owner,
        repo: ref.repo,
        branch: branch,
        root: root,
        activate: args['activate'] as bool,
        include: include.isEmpty ? RepositoryEntry.defaultInclude : include,
        exclude: exclude.isEmpty ? RepositoryEntry.defaultExclude : exclude,
        pin: pin,
      );

      await manifest.add(entry);
      stdout.writeln('Added "$name" (${entry.url}, branch $branch, root "${entry.root}") to ${home.manifestPath}');

      stdout.writeln(
        'Reminder: rules and skills steer Claude and may bundle scripts. Review ${entry.url} '
        '(or run `claude-sync scan $name`) before relying on it.',
      );

      final lock = await service.sync(entry, await lockStore.load(), force: args['force'] as bool);
      await lockStore.save(lock);
      return 0;
    });
  }
}
