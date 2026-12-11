import 'dart:io';

import 'package:path/path.dart' as p;

import '../errors.dart';
import '../format.dart';
import '../scanner/pattern_scanner.dart';
import 'claude_sync_command.dart';

final class ScanCommand extends ClaudeSyncCommand {
  ScanCommand() {
    argParser.addFlag(
      'builtin',
      negatable: false,
      help: 'Use the built-in pattern grep even when SkillSpector is available.',
    );
  }

  @override
  String get name => 'scan';

  @override
  String get description =>
      'Scan downloaded repositories for malicious content before activating them. Uses NVIDIA SkillSpector when '
      'installed (or its Docker image, run without network access), otherwise a built-in grep.';

  @override
  String get invocation => 'claude-sync scan [name] [--builtin]';

  @override
  Future<int> run() async {
    final entries = await selectEntries();
    final builtin = argResults!['builtin'] as bool;
    var exit = 0;

    for (final entry in entries) {
      final mirror = home.mirrorDir(entry);
      if (!await Directory(mirror).exists()) {
        stderr.writeln('${entry.name}: not downloaded yet; run `claude-sync update ${entry.name}`');
        exit = 1;
        continue;
      }

      stdout.writeln('Scanning ${entry.name} (${home.relative(mirror)})');
      final code = await _scan(mirror, builtin: builtin);
      if (code != 0) exit = code;
    }

    stdout.writeln(
      '\nAutomated scans catch known patterns only. Read the rules and skills you activate, '
      'especially scripts, hooks and allowed-tools.',
    );
    return exit;
  }

  Future<int> _scan(String mirror, {required bool builtin}) async {
    final skills = p.join(mirror, 'skills');
    var external = 0;

    if (!builtin && await Directory(skills).exists()) {
      if (await _runs('skillspector', ['--version'])) {
        stdout.writeln('Scanner: SkillSpector (local)');
        external = await _inherit('skillspector', ['scan', skills, '--recursive', '--no-llm']);
      } else if (await _runs('docker', ['image', 'inspect', 'skillspector'])) {
        stdout.writeln('Scanner: SkillSpector (Docker, no network, read-only mount)');
        external = await _inherit('docker', [
          'run',
          '--rm',
          '--network',
          'none',
          '--read-only',
          '--tmpfs',
          '/tmp',
          '-v',
          '$skills:/scan:ro',
          'skillspector',
          'scan',
          '/scan',
          '--recursive',
          '--no-llm',
        ]);
      } else {
        stdout.writeln(
          'SkillSpector not found (https://github.com/NVIDIA/SkillSpector); using the built-in pattern grep only.',
        );
      }
    }

    // SkillSpector reads skills/ only, so the grep also covers rules/ and docs/.
    stdout.writeln('Built-in pattern grep (whole mirror)');
    final report = await const PatternScanner().scan(mirror);
    report.findings.forEach(stdout.writeln);
    for (final (reason, paths) in [('binary', report.binaries), ('larger than 5 MB', report.oversized)]) {
      if (paths.isEmpty) continue;
      stdout.writeln(
        '${paths.length} $reason file(s) could not be scanned; review them by hand:\n'
        '${paths.map((path) => '  ${sanitizeForTerminal(path)}').join('\n')}',
      );
    }
    stdout.writeln(
      report.findings.isEmpty ? 'No suspicious patterns found.' : '${report.findings.length} finding(s) to review.',
    );
    return external != 0 || report.findings.isNotEmpty || report.binaries.isNotEmpty || report.oversized.isNotEmpty
        ? 1
        : 0;
  }

  static Future<bool> _runs(String executable, List<String> arguments) async {
    try {
      return (await Process.run(executable, arguments)).exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  static Future<int> _inherit(String executable, List<String> arguments) async {
    try {
      return await (await Process.start(executable, arguments, mode: ProcessStartMode.inheritStdio)).exitCode;
    } on ProcessException catch (error) {
      throw ClaudeSyncException('Could not run $executable: ${error.message}');
    }
  }
}
