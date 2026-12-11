/// Sync rules, skills and docs from public GitHub `.claude` repositories into
/// the Claude Code configuration directory.
library;

import 'package:args/command_runner.dart';

import 'src/commands/add_command.dart';
import 'src/commands/diff_command.dart';
import 'src/commands/list_command.dart';
import 'src/commands/pin_command.dart';
import 'src/commands/remove_command.dart';
import 'src/commands/resolve_command.dart';
import 'src/commands/scan_command.dart';
import 'src/commands/update_command.dart';

export 'src/errors.dart';

/// The `claude-sync` command tree.
CommandRunner<int> buildRunner() =>
    CommandRunner<int>(
        'claude-sync',
        'Sync rules, skills and docs from public GitHub .claude repositories into ~/.claude.',
      )
      ..argParser.addOption(
        'claude-home',
        help: 'Claude Code config directory. Defaults to CLAUDE_CONFIG_DIR, then ~/.claude.',
      )
      ..addCommand(AddCommand())
      ..addCommand(UpdateCommand())
      ..addCommand(ListCommand())
      ..addCommand(PinCommand())
      ..addCommand(RemoveCommand())
      ..addCommand(DiffCommand())
      ..addCommand(ResolveCommand())
      ..addCommand(ScanCommand());
