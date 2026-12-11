import 'dart:io';

import 'package:path/path.dart' as p;

import 'errors.dart';
import 'manifest/repository_entry.dart';

/// The Claude Code configuration directory (`~/.claude` by default) and the
/// locations claude-sync reads from and writes to inside it.
final class ClaudeHome {
  const ClaudeHome(this.root);

  /// Skill folders Claude Code manages itself. The Resolver never touches them.
  static const reservedSkillDirs = {'synced', '.trash'};

  final String root;

  /// Resolves the home directory: [override] first, then `CLAUDE_CONFIG_DIR`,
  /// then `%USERPROFILE%\.claude` (or `$HOME/.claude`).
  factory ClaudeHome.resolve(String? override) {
    if (override != null && override.trim().isNotEmpty) {
      return ClaudeHome(p.normalize(p.absolute(override)));
    }

    final env = Platform.environment;
    final configDir = env['CLAUDE_CONFIG_DIR'];
    if (configDir != null && configDir.trim().isNotEmpty) {
      return ClaudeHome(p.normalize(p.absolute(configDir)));
    }

    final userHome = env['USERPROFILE'] ?? env['HOME'];
    if (userHome == null || userHome.trim().isEmpty) {
      throw ClaudeSyncException('Cannot locate the user home directory; pass --claude-home.');
    }
    return ClaudeHome(p.join(userHome, '.claude'));
  }

  String get manifestPath => p.join(root, 'claude-sync.yaml');
  String get lockPath => p.join(root, 'claude-sync.lock.json');
  String get externalDir => p.join(root, 'external');
  String get rulesDir => p.join(root, 'rules');
  String get skillsDir => p.join(root, 'skills');

  /// Where downloads land before they are moved into the mirror.
  String stagingDir(RepositoryEntry entry) => p.join(externalDir, '.staging', entry.name);

  /// The raw mirror of a repository: `external/<owner>/<repo>`.
  String mirrorDir(RepositoryEntry entry) => p.join(externalDir, entry.owner, entry.repo);

  /// Where a repository's rules are activated: `rules/external/<name>`.
  String activatedRulesDir(String name) => p.join(rulesDir, 'external', name);

  /// Converts a POSIX path relative to [root] into an absolute native path.
  String resolve(String relativePath) => p.joinAll([root, ...relativePath.split('/')]);

  /// Converts an absolute native path inside [root] into a POSIX relative path.
  String relative(String path) => p.split(p.relative(path, from: root)).join('/');
}
