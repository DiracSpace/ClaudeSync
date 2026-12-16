import 'dart:io';

import 'package:path/path.dart' as p;

import '../claude_home.dart';
import '../downloader/git_blob_sha.dart';
import '../errors.dart';
import '../file_system.dart';
import '../git_ignore.dart';
import '../lock/lock_store.dart';
import '../manifest/repository_entry.dart';

/// The outcome of activating one repository.
final class ResolveResult {
  const ResolveResult({required this.lock, required this.activated, required this.removed, required this.conflicts});

  /// The lock with updated ownership (including any paths taken over with `force`).
  final LockFile lock;
  final List<String> activated;
  final List<String> removed;

  /// Human-readable reasons why a path was skipped.
  final List<String> conflicts;
}

/// Activates mirrored content so Claude Code discovers it, by copying:
///
/// * `<mirror>/rules/**/*.md` → `rules/external/<name>/…`
/// * every top-level folder in `<mirror>/skills/` → `skills/<folder>/`
///   (support folders without a SKILL.md included, since sibling skills
///   reference them by relative path)
///
/// It only ever deletes paths the lock records as owned by the repository,
/// and never touches the skill folders Claude Code manages itself.
final class Resolver {
  const Resolver(this._home, this._gitIgnore);

  final ClaudeHome _home;
  final GitIgnore _gitIgnore;

  Future<ResolveResult> resolve(RepositoryEntry entry, LockFile lock, {bool force = false}) async {
    final repositoryLock = lock.repositories[entry.name];
    if (repositoryLock == null) {
      throw ClaudeSyncException('"${entry.name}" has not been downloaded yet; run `claude-sync update ${entry.name}`.');
    }

    if (!entry.activate) {
      final removed = await deactivate(entry.name, repositoryLock);
      return ResolveResult(
        lock: lock.withRepository(entry.name, repositoryLock.withActivated([])),
        activated: const [],
        removed: removed,
        conflicts: const [],
      );
    }

    final mirrorDir = _home.mirrorDir(entry);
    final activated = [...await _activateRules(entry, mirrorDir)];
    await _gitIgnore.markDirectory(p.join(_home.rulesDir, 'external'));
    final conflicts = <String>[];
    var updatedLock = lock;

    final skillsSource = Directory(p.join(mirrorDir, 'skills'));
    final skillFolders = await skillsSource.exists()
        ? [
            await for (final entity in skillsSource.list(followLinks: false))
              if (entity is Directory) entity,
          ]
        : <Directory>[];

    for (final source in skillFolders) {
      final folder = p.basename(source.path);
      final activatedPath = 'skills/$folder';
      final target = _home.resolve(activatedPath);

      if (ClaudeHome.reservedSkillDirs.contains(folder)) {
        conflicts.add('$activatedPath is managed by Claude Code; skipped.');
        continue;
      }

      final ownedByThis = repositoryLock.activated.contains(activatedPath);
      final otherOwner = updatedLock.ownerOf(activatedPath, except: entry.name);
      final exists = await FileSystemEntity.type(target, followLinks: false) != FileSystemEntityType.notFound;

      if (exists && !ownedByThis && !force) {
        conflicts.add(
          otherOwner == null
              ? '$activatedPath already exists and is not managed by claude-sync; skipped (use --force to overwrite).'
              : '$activatedPath is already provided by "$otherOwner"; skipped (use --force to take it over).',
        );
        continue;
      }

      if (otherOwner != null) {
        final other = updatedLock.repositories[otherOwner]!;
        updatedLock = updatedLock.withRepository(
          otherOwner,
          other.withActivated(other.activated.where((path) => path != activatedPath)),
        );
      }

      await deletePath(target);
      await copyDirectory(source.path, target);
      await _gitIgnore.markDirectory(target);
      activated.add(activatedPath);
    }

    final removed = repositoryLock.activated.where((path) => !activated.contains(path)).toList();
    for (final path in removed) {
      await _deleteOwned(path);
    }
    await _pruneRulesDir(entry.name);

    return ResolveResult(
      lock: updatedLock.withRepository(entry.name, repositoryLock.withActivated(activated)),
      activated: List.unmodifiable(activated..sort()),
      removed: List.unmodifiable(removed..sort()),
      conflicts: List.unmodifiable(conflicts),
    );
  }

  /// Deletes every path [lock] says this repository activated.
  Future<List<String>> deactivate(String name, RepositoryLock lock) async {
    for (final path in lock.activated) {
      await _deleteOwned(path);
    }
    await _pruneRulesDir(name);
    return List.unmodifiable(lock.activated);
  }

  /// Activated files that are missing or differ from the locked blob SHA.
  Future<List<String>> findDrift(RepositoryEntry entry, RepositoryLock lock) async {
    final rulesPrefix = '${_home.relative(_home.activatedRulesDir(entry.name))}/';
    final drift = <String>[];

    for (final activatedPath in lock.activated) {
      // Maps each activated path back to the mirror files it was copied from.
      final sources = activatedPath.startsWith(rulesPrefix)
          ? {activatedPath: 'rules/${activatedPath.substring(rulesPrefix.length)}'}
          : {
              for (final file in lock.files.keys)
                if (file.startsWith('$activatedPath/')) file: file,
            };

      for (final MapEntry(key: targetPath, value: sourcePath) in sources.entries) {
        // The git-ignore marker replaces a .gitignore at the top of a skill folder; nested ones are untouched.
        if (_gitIgnore.enabled &&
            p.posix.split(sourcePath).length == 3 &&
            p.posix.split(sourcePath).first == 'skills' &&
            p.posix.basename(sourcePath) == GitIgnore.markerName) {
          continue;
        }

        final actual = await gitBlobShaOfFile(_home.resolve(targetPath));
        if (actual == null) {
          drift.add('missing   $targetPath');
        } else if (actual != lock.files[sourcePath]) {
          drift.add('modified  $targetPath');
        }
      }
    }

    return drift..sort();
  }

  Future<List<String>> _activateRules(RepositoryEntry entry, String mirrorDir) async {
    final source = p.join(mirrorDir, 'rules');
    final targetDir = _home.activatedRulesDir(entry.name);
    final activated = <String>[];

    for (final path in await listFilesRelative(source)) {
      if (p.extension(path).toLowerCase() != '.md') continue;

      final target = joinPosix(targetDir, path);
      await copyFile(joinPosix(source, path), target);
      activated.add(_home.relative(target));
    }

    return activated;
  }

  /// Deletes an activated path, refusing anything outside `rules/` and
  /// `skills/` or inside a reserved skill folder, so a corrupted lock cannot
  /// delete unrelated files.
  Future<void> _deleteOwned(String activatedPath) async {
    final path = _home.resolve(activatedPath);
    final inRules = p.isWithin(_home.rulesDir, path);
    final inSkills = p.isWithin(_home.skillsDir, path);
    final skillFolder = inSkills ? p.split(p.relative(path, from: _home.skillsDir)).first : null;

    if ((!inRules && !inSkills) || ClaudeHome.reservedSkillDirs.contains(skillFolder)) {
      throw ClaudeSyncException('Refusing to delete "$activatedPath": it is not a path claude-sync manages.');
    }
    await deletePath(path);
  }

  Future<void> _pruneRulesDir(String name) async {
    await removeEmptyDirectories(_home.activatedRulesDir(name), includeSelf: true);
    await _gitIgnore.removeMarkerIfAlone(p.join(_home.rulesDir, 'external'));
    await removeEmptyDirectories(p.join(_home.rulesDir, 'external'), includeSelf: true);
  }
}
