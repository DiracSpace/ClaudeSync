#!/usr/bin/env dart

/// claude-sync — pull rules, skills and docs from public GitHub `.claude`
/// repositories into `~/.claude`, keeping them separate from your own files.
///
/// Two layers, run in order:
///   1. Downloader — GitHub Trees API → `~/.claude/external/<owner>/<repo>/`,
///                   filtered by the manifest's include/exclude globs. Only
///                   files whose git blob SHA changed are downloaded.
///   2. Resolver   — copies `external/` content where Claude Code finds it:
///                   `rules/external/<name>/` and flat `skills/<folder>/`.
///
/// State:
///   `~/.claude/claude-sync.yaml`      — manifest (yours to edit)
///   `~/.claude/claude-sync.lock.json` — commits, blob SHAs, owned paths, history
///
/// Usage:
///   claude-sync add https://github.com/AlexCR97/.claude
///   claude-sync update [name]
///   claude-sync list
///   claude-sync diff alexcr97
///   claude-sync resolve [name]
///   claude-sync remove alexcr97
///
/// Set CLAUDE_SYNC_GITHUB_TOKEN (no scopes needed) to raise the API limit from 60 to 5,000 requests per hour.
library;

import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:claude_sync/claude_sync.dart';

Future<void> main(List<String> arguments) async {
  try {
    exitCode = await buildRunner().run(arguments) ?? 0;
  } on UsageException catch (error) {
    stderr.writeln(error);
    exitCode = 64;
  } on Exception catch (error) {
    stderr.writeln('Failed: $error');
    exitCode = 1;
  } on Error catch (error) {
    stderr.writeln('Unexpected error: $error');
    exitCode = 70;
  }
}
