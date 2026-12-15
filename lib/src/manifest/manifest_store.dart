import 'dart:io';

import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import '../errors.dart';
import 'repository_entry.dart';

/// Reads and edits `claude-sync.yaml`. Edits go through [YamlEditor] so
/// comments and formatting written by hand survive `add` and `remove`.
final class ManifestStore {
  const ManifestStore(this.path);

  final String path;

  Future<List<RepositoryEntry>> load() async {
    final content = await _read();
    final repositories = (loadYaml(content) as YamlMap?)?['repositories'];

    if (repositories == null) return [];
    if (repositories is! YamlList) {
      throw FormatException('"repositories" in $path must be a list.');
    }

    final entries = [for (final item in repositories) RepositoryEntry.fromYaml(item as YamlMap)];
    final duplicate = _firstDuplicate(entries.map((entry) => entry.name));
    if (duplicate != null) throw FormatException('Duplicate repository name "$duplicate" in $path.');

    return List.unmodifiable(entries);
  }

  /// Whether claude-sync may hide what it copies from git: the top-level
  /// `gitIgnore` key, true when absent.
  Future<bool> gitIgnoreEnabled() async {
    final value = (loadYaml(await _read()) as YamlMap?)?['gitIgnore'];
    if (value == null) return true;
    if (value is! bool) throw FormatException('"gitIgnore" in $path must be true or false.');
    return value;
  }

  /// Case-insensitive lookup; null when no entry has that name.
  Future<RepositoryEntry?> find(String name) async {
    final normalized = name.toLowerCase();
    for (final entry in await load()) {
      if (entry.name == normalized) return entry;
    }
    return null;
  }

  Future<void> add(RepositoryEntry entry) async {
    if (await find(entry.name) != null) {
      throw ClaudeSyncException(
        'A repository named "${entry.name}" is already in the manifest; pass --name to pick another.',
      );
    }

    final editor = YamlEditor(await _read());
    final document = editor.parseAt([]);

    if (document is! YamlMap) {
      editor.update([], {
        'repositories': [entry.toYaml()],
      });
    } else if (document['repositories'] == null) {
      editor.update(['repositories'], [entry.toYaml()]);
    } else {
      editor.appendToList(['repositories'], entry.toYaml());
    }

    await _write(editor.toString());
  }

  /// Removes the entry named [name]. Returns false when it was not found.
  Future<bool> remove(String name) async {
    final normalized = name.toLowerCase();
    final entries = await load();
    final index = entries.indexWhere((entry) => entry.name == normalized);
    if (index < 0) return false;

    final editor = YamlEditor(await _read())..remove(['repositories', index]);
    await _write(editor.toString());
    return true;
  }

  /// Sets or clears (null) the pin of the entry named [name]. Returns false when it was not found.
  Future<bool> setPin(String name, String? sha) async {
    final normalized = name.toLowerCase();
    final entries = await load();
    final index = entries.indexWhere((entry) => entry.name == normalized);
    if (index < 0) return false;

    final editor = YamlEditor(await _read());
    final path = ['repositories', index, 'pin'];
    if (sha != null) {
      editor.update(path, sha);
    } else if ((editor.parseAt(['repositories', index]) as YamlMap).containsKey('pin')) {
      editor.remove(path);
    }

    await _write(editor.toString());
    return true;
  }

  Future<String> _read() async {
    final file = File(path);
    return await file.exists() ? await file.readAsString() : '';
  }

  Future<void> _write(String content) async {
    await File(path).parent.create(recursive: true);
    await File(path).writeAsString(content.endsWith('\n') ? content : '$content\n');
  }

  static String? _firstDuplicate(Iterable<String> names) {
    final seen = <String>{};
    for (final name in names) {
      if (!seen.add(name)) return name;
    }
    return null;
  }
}
