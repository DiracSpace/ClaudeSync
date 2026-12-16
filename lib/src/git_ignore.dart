import 'dart:io';

import 'package:path/path.dart' as p;

import 'claude_home.dart';

/// Keeps the content claude-sync copies into the Claude home out of the user's
/// own git history, when the home is a git repository.
///
/// It never edits a file the user tracks. Instead it writes a `.gitignore`
/// holding `*` inside each folder it owns (the mirror, the activated rules and
/// every activated skill folder). Git ignores such a file together with its
/// siblings, so the folder disappears from `git status`, and the marker is
/// deleted with its folder. The lock file sits at the root and cannot hide
/// itself, so it goes into `.git/info/exclude`, which is never committed.
final class GitIgnore {
  const GitIgnore(this._home, {this.enabled = true});

  /// False when the manifest sets `gitIgnore: false`.
  final bool enabled;

  final ClaudeHome _home;

  static const markerName = '.gitignore';
  static const markerContent = '# Written by claude-sync: this folder is copied content, not yours to commit.\n*\n';

  bool get _active =>
      enabled &&
      FileSystemEntity.typeSync(p.join(_home.root, '.git'), followLinks: false) != FileSystemEntityType.notFound;

  /// Writes the marker into [directory] when it exists.
  Future<void> markDirectory(String directory) async {
    if (!_active || !await Directory(directory).exists()) return;

    final marker = File(p.join(directory, markerName));
    if (await marker.exists() && await marker.readAsString() == markerContent) return;
    await marker.writeAsString(markerContent);
  }

  /// Marks `external/`, creating it first, so that downloads never show up.
  Future<void> markExternal() async {
    if (!_active) return;
    await Directory(_home.externalDir).create(recursive: true);
    await markDirectory(_home.externalDir);
  }

  /// Adds the lock file to the repository's `info/exclude` once. For a
  /// worktree or submodule home, where `.git` is a file, it follows the
  /// `gitdir:` pointer to the shared git directory.
  Future<void> excludeLockFile() async {
    if (!_active) return;

    final gitDirectory = await _gitDirectory();
    if (gitDirectory == null) return;

    final entry = '/${p.basename(_home.lockPath)}';
    final exclude = File(p.join(gitDirectory, 'info', 'exclude'));
    final current = await exclude.exists() ? await exclude.readAsString() : '';
    if (current.split('\n').contains(entry)) return;

    await exclude.parent.create(recursive: true);
    await exclude.writeAsString('$current${current.isEmpty || current.endsWith('\n') ? '' : '\n'}$entry\n');
  }

  /// The git directory that holds `info/exclude`: `.git` itself, or the common
  /// directory a `.git` file points to. Null when it cannot be found.
  Future<String?> _gitDirectory() async {
    final dotGit = p.join(_home.root, '.git');

    switch (await FileSystemEntity.type(dotGit, followLinks: false)) {
      case FileSystemEntityType.directory:
        return dotGit;
      case FileSystemEntityType.file:
        final match = RegExp(r'^gitdir:\s*(.+)$', multiLine: true).firstMatch(await File(dotGit).readAsString());
        if (match == null) return null;

        final gitDir = p.normalize(p.join(_home.root, match.group(1)!.trim()));
        final commonDir = File(p.join(gitDir, 'commondir'));
        if (!await commonDir.exists()) return gitDir;
        return p.normalize(p.join(gitDir, (await commonDir.readAsString()).trim()));
      default:
        return null;
    }
  }

  /// Deletes the marker of [directory] when nothing else is left in it.
  /// A `.gitignore` the user wrote is never deleted.
  Future<void> removeMarkerIfAlone(String directory) async {
    if (!await Directory(directory).exists()) return;

    final entries = await Directory(directory).list(followLinks: false).toList();
    if (entries.length != 1 || p.basename(entries.single.path) != markerName) return;

    final marker = File(entries.single.path);
    if (await marker.readAsString() == markerContent) {
      await marker.delete();
    }
  }
}
