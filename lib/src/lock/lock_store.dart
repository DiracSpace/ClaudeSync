import 'dart:convert';
import 'dart:io';

/// One sync of a repository, kept in the lock so its history can be audited.
final class SyncHistoryEntry {
  const SyncHistoryEntry({
    required this.from,
    required this.to,
    required this.at,
    required this.added,
    required this.modified,
    required this.removed,
  });

  final String? from;
  final String to;
  final DateTime at;
  final int added;
  final int modified;
  final int removed;

  factory SyncHistoryEntry.fromJson(Map<String, dynamic> json) => SyncHistoryEntry(
    from: json['from'] as String?,
    to: json['to'] as String,
    at: DateTime.parse(json['at'] as String),
    added: json['added'] as int? ?? 0,
    modified: json['modified'] as int? ?? 0,
    removed: json['removed'] as int? ?? 0,
  );

  Map<String, Object?> toJson() => {
    'from': from,
    'to': to,
    'at': at.toUtc().toIso8601String(),
    'added': added,
    'modified': modified,
    'removed': removed,
  };
}

/// What claude-sync knows about one repository: the synced commit, every
/// mirrored file with its git blob SHA, and every path the Resolver owns.
final class RepositoryLock {
  const RepositoryLock({
    required this.mirror,
    required this.commitSha,
    required this.syncedAt,
    required this.files,
    required this.activated,
    required this.history,
  });

  /// The mirror folder, relative to the Claude home (`external/<owner>/<repo>`).
  final String mirror;
  final String commitSha;
  final DateTime syncedAt;

  /// POSIX path relative to the repository root folder → git blob SHA.
  final Map<String, String> files;

  /// Paths relative to the Claude home that the Resolver created and owns.
  final List<String> activated;
  final List<SyncHistoryEntry> history;

  RepositoryLock withActivated(Iterable<String> paths) => RepositoryLock(
    mirror: mirror,
    commitSha: commitSha,
    syncedAt: syncedAt,
    files: files,
    activated: List.unmodifiable(paths.toSet().toList()..sort()),
    history: history,
  );

  factory RepositoryLock.fromJson(Map<String, dynamic> json) => RepositoryLock(
    mirror: json['mirror'] as String,
    commitSha: json['commitSha'] as String,
    syncedAt: DateTime.parse(json['syncedAt'] as String),
    files: Map.unmodifiable((json['files'] as Map<String, dynamic>? ?? {}).cast<String, String>()),
    activated: List.unmodifiable((json['activated'] as List<dynamic>? ?? []).cast<String>()),
    history: List.unmodifiable([
      for (final item in json['history'] as List<dynamic>? ?? [])
        SyncHistoryEntry.fromJson(item as Map<String, dynamic>),
    ]),
  );

  Map<String, Object> toJson() => {
    'mirror': mirror,
    'commitSha': commitSha,
    'syncedAt': syncedAt.toUtc().toIso8601String(),
    'files': Map.fromEntries(files.entries.toList()..sort((a, b) => a.key.compareTo(b.key))),
    'activated': activated,
    'history': [for (final entry in history) entry.toJson()],
  };
}

/// The whole `claude-sync.lock.json` document. Immutable: every change
/// returns a new instance.
final class LockFile {
  const LockFile(this.repositories);

  static const version = 1;
  static const empty = LockFile({});

  final Map<String, RepositoryLock> repositories;

  LockFile withRepository(String name, RepositoryLock lock) =>
      LockFile(Map.unmodifiable({...repositories, name: lock}));

  LockFile withoutRepository(String name) => LockFile(Map.unmodifiable({...repositories}..remove(name)));

  /// The repository (other than [except]) whose lock owns [activatedPath], if any.
  String? ownerOf(String activatedPath, {String? except}) {
    for (final MapEntry(key: name, value: lock) in repositories.entries) {
      if (name != except && lock.activated.contains(activatedPath)) return name;
    }
    return null;
  }

  factory LockFile.fromJson(Map<String, dynamic> json) {
    final fileVersion = json['version'];
    if (fileVersion != version) throw FormatException('Unsupported lock file version: $fileVersion');

    final repositories = json['repositories'] as Map<String, dynamic>? ?? {};
    return LockFile(
      Map.unmodifiable({
        for (final MapEntry(:key, :value) in repositories.entries)
          key: RepositoryLock.fromJson(value as Map<String, dynamic>),
      }),
    );
  }

  Map<String, Object> toJson() => {
    'version': version,
    'repositories': {for (final name in repositories.keys.toList()..sort()) name: repositories[name]!.toJson()},
  };
}

/// Reads and writes `claude-sync.lock.json`.
final class LockStore {
  const LockStore(this.path);

  final String path;

  Future<LockFile> load() async {
    final file = File(path);
    if (!await file.exists()) return LockFile.empty;
    return LockFile.fromJson(jsonDecode(await file.readAsString()) as Map<String, dynamic>);
  }

  /// Writes to a temp file first so a crash never leaves a half-written lock.
  Future<void> save(LockFile lock) async {
    final temp = File('$path.tmp');
    await temp.parent.create(recursive: true);
    await temp.writeAsString('${const JsonEncoder.withIndent('  ').convert(lock.toJson())}\n');
    await temp.rename(path);
  }
}
