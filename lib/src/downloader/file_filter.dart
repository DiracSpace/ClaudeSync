import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../format.dart';
import '../github/github_client.dart';
import '../manifest/repository_entry.dart';

/// Selects which repository files are mirrored, using the entry's `root`,
/// `include` and `exclude` settings.
final class FileFilter {
  FileFilter({required String root, required List<String> include, required List<String> exclude})
    : _prefix = root.isEmpty ? '' : '$root/',
      _include = [for (final pattern in include) Glob(pattern, context: p.posix)],
      _exclude = [for (final pattern in exclude) Glob(pattern, context: p.posix)];

  factory FileFilter.forEntry(RepositoryEntry entry) =>
      FileFilter(root: entry.root, include: entry.include, exclude: entry.exclude);

  final String _prefix;
  final List<Glob> _include;
  final List<Glob> _exclude;

  /// The path relative to `root` if [repositoryPath] is selected, otherwise null.
  String? select(String repositoryPath) {
    if (!repositoryPath.startsWith(_prefix)) return null;

    final relative = repositoryPath.substring(_prefix.length);
    if (relative.isEmpty) return null;
    if (!_include.any((glob) => glob.matches(relative))) return null;
    if (_exclude.any((glob) => glob.matches(relative))) return null;

    return relative;
  }

  /// Relative path → blob SHA for every selected regular file in [tree].
  ///
  /// Throws if a selected path could escape the mirror when written to disk.
  Map<String, String> selectTree(List<TreeEntry> tree) => {
    for (final entry in tree)
      if (entry.isFile)
        if (select(entry.path) case final relative?) _requireSafe(relative): entry.sha,
  };

  /// Total bytes of the regular files [selectTree] would pick.
  int selectedSize(List<TreeEntry> tree) => [
    for (final entry in tree)
      if (entry.isFile && select(entry.path) != null) entry.size,
  ].fold(0, (total, size) => total + size);

  // Git allows `\`, `:` and `..` inside a file name. Written on Windows they
  // would traverse out of the mirror or open an NTFS alternate data stream.
  static final _unsafeCharacters = RegExp(r'[\x00-\x1f\\:*?"<>|]');
  static final _windowsDevice = RegExp(r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)', caseSensitive: false);

  static String _requireSafe(String relativePath) {
    for (final segment in relativePath.split('/')) {
      final unsafe =
          segment.isEmpty ||
          segment == '.' ||
          segment == '..' ||
          segment.endsWith('.') ||
          segment.endsWith(' ') ||
          _unsafeCharacters.hasMatch(segment) ||
          _windowsDevice.hasMatch(segment);

      if (unsafe) {
        throw ClaudeSyncException('Refusing unsafe path in repository: "${sanitizeForTerminal(relativePath)}".');
      }
    }
    return relativePath;
  }
}

/// Finds the folder holding `rules/` or `skills/`: the repository root (a
/// repo meant to be cloned as `~/.claude`) or a nested `.claude/` folder.
String detectRoot(List<TreeEntry> tree) {
  final paths = tree.map((entry) => entry.path).toSet();

  for (final root in const ['', '.claude']) {
    final prefix = root.isEmpty ? '' : '$root/';
    if (paths.contains('${prefix}rules') || paths.contains('${prefix}skills')) return root;
  }

  throw const ClaudeSyncException(
    'Could not find rules/ or skills/ at the repository root or under .claude/; pass --root.',
  );
}
