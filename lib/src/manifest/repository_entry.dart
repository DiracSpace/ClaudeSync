import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

/// The owner and repository name parsed from a GitHub URL.
final class GitHubRepositoryRef {
  const GitHubRepositoryRef(this.owner, this.repo);

  final String owner;
  final String repo;

  /// Parses `https://github.com/<owner>/<repo>` (optionally with `.git`, a
  /// trailing slash or extra path such as `/tree/main`).
  factory GitHubRepositoryRef.parse(String url) {
    final uri = Uri.tryParse(url.trim());
    final host = uri?.host.toLowerCase();

    if (uri == null || (host != 'github.com' && host != 'www.github.com')) {
      throw FormatException('Not a github.com repository URL: $url');
    }

    final segments = uri.pathSegments.where((segment) => segment.isNotEmpty).toList();
    if (segments.length < 2) {
      throw FormatException('Expected https://github.com/<owner>/<repo>, got: $url');
    }

    final repo = segments[1].endsWith('.git') ? segments[1].substring(0, segments[1].length - 4) : segments[1];
    for (final part in [segments[0], repo]) {
      if (part == '.' || part == '..' || !_namePattern.hasMatch(part)) {
        throw FormatException('Invalid GitHub owner or repository name "$part" in: $url');
      }
    }
    return GitHubRepositoryRef(segments[0], repo);
  }

  /// What GitHub allows in owner and repository names. Also keeps them safe
  /// as folder names under `external/`.
  static final _namePattern = RegExp(r'^[A-Za-z0-9._-]+$');

  String get url => 'https://github.com/$owner/$repo';
}

/// One repository in the manifest (`claude-sync.yaml`).
final class RepositoryEntry {
  const RepositoryEntry({
    required this.name,
    required this.owner,
    required this.repo,
    required this.branch,
    required this.root,
    required this.activate,
    required this.include,
    required this.exclude,
    this.pin,
  });

  static const defaultInclude = ['rules/**', 'skills/**', 'docs/**'];
  static const defaultExclude = ['**/settings.json', '**/settings.local.json', '**/__pycache__/**', '**/*.pyc'];

  static final _namePattern = RegExp(r'^[a-z0-9][a-z0-9._-]*$');

  /// Unique, lowercase key used by `remove`, `diff` and as the folder name
  /// under `rules/external/`.
  final String name;
  final String owner;
  final String repo;
  final String branch;

  /// Folder inside the repository that holds `rules/`, `skills/` and `docs/`
  /// (`""` for the repository root, `.claude` for a nested folder).
  final String root;

  /// When false the repository is downloaded but not activated.
  final bool activate;

  /// Globs, relative to [root], selecting the files to download.
  final List<String> include;

  /// Globs, relative to [root], removing files from [include].
  final List<String> exclude;

  /// Full commit SHA to stay on instead of following [branch]. Updates then
  /// never move until the pin is changed.
  final String? pin;

  String get url => 'https://github.com/$owner/$repo';

  static final _commitSha = RegExp(r'^[0-9a-f]{40}$');

  /// Lowercases and checks a pinned commit: the full 40-character SHA.
  static String normalizePin(String sha) {
    final normalized = sha.trim().toLowerCase();
    if (!_commitSha.hasMatch(normalized)) throw FormatException('A pin must be a full 40-character commit SHA: $sha');
    return normalized;
  }

  /// Lowercases [name] and checks it is safe to use as a folder name.
  static String normalizeName(String name) {
    final normalized = name.trim().toLowerCase();
    if (!_namePattern.hasMatch(normalized)) {
      throw FormatException('Invalid repository name "$name": use letters, digits, ".", "_" or "-".');
    }
    return normalized;
  }

  factory RepositoryEntry.fromYaml(YamlMap yaml) {
    final url = yaml['url'];
    final name = yaml['name'];
    final branch = yaml['branch'];

    if (url is! String) throw FormatException('Manifest entry is missing "url": $yaml');
    if (name is! String) throw FormatException('Manifest entry is missing "name": $yaml');
    if (branch is! String) throw FormatException('Manifest entry "$name" is missing "branch".');

    final ref = GitHubRepositoryRef.parse(url);
    return RepositoryEntry(
      name: normalizeName(name),
      owner: ref.owner,
      repo: ref.repo,
      branch: branch,
      root: _normalizeRoot(yaml['root'] as String? ?? ''),
      activate: yaml['activate'] as bool? ?? true,
      include: _stringList(yaml['include']) ?? defaultInclude,
      exclude: _stringList(yaml['exclude']) ?? defaultExclude,
      pin: '${yaml['pin'] ?? ''}'.trim().isEmpty ? null : normalizePin('${yaml['pin']}'),
    );
  }

  /// The manifest representation. Globs are single-quoted so they stay
  /// readable (a leading `*` would otherwise be escaped in double quotes).
  Map<String, Object> toYaml() => {
    'name': name,
    'url': url,
    'branch': branch,
    'root': root,
    'activate': activate,
    'include': _globList(include),
    'exclude': _globList(exclude),
    'pin': ?pin,
  };

  static YamlNode _globList(List<String> globs) => wrapAsYamlNode([
    for (final glob in globs) wrapAsYamlNode(glob, scalarStyle: ScalarStyle.SINGLE_QUOTED),
  ], collectionStyle: CollectionStyle.BLOCK);

  static String _normalizeRoot(String root) => root.replaceAll('\\', '/').replaceAll(RegExp(r'^/+|/+$'), '');

  static List<String>? _stringList(Object? value) =>
      value is YamlList ? List.unmodifiable(value.map((item) => '$item')) : null;
}
