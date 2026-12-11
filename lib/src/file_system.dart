import 'dart:io';

import 'package:path/path.dart' as p;

/// Joins a POSIX relative path onto a native [base] directory.
String joinPosix(String base, String posixRelative) => p.joinAll([base, ...posixRelative.split('/')]);

/// Deletes a file, link or directory (recursively) if it exists.
Future<void> deletePath(String path) async {
  final type = await FileSystemEntity.type(path, followLinks: false);

  switch (type) {
    case FileSystemEntityType.notFound:
      return;
    case FileSystemEntityType.directory:
      await Directory(path).delete(recursive: true);
    case FileSystemEntityType.link:
      await Link(path).delete();
    default:
      await File(path).delete();
  }
}

/// Copies a single file, creating the target's parent directories.
Future<void> copyFile(String source, String target) async {
  await Directory(p.dirname(target)).create(recursive: true);
  await File(source).copy(target);
}

/// Copies every file under [source] into [target], keeping the relative layout.
Future<void> copyDirectory(String source, String target) async {
  await Directory(target).create(recursive: true);

  await for (final entity in Directory(source).list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    await copyFile(entity.path, p.join(target, p.relative(entity.path, from: source)));
  }
}

/// Moves a file into place, replacing whatever is at [target].
Future<void> moveFile(String source, String target) async {
  await Directory(p.dirname(target)).create(recursive: true);
  await deletePath(target);

  try {
    await File(source).rename(target);
  } on FileSystemException {
    // rename fails across volumes; fall back to copy + delete.
    await File(source).copy(target);
    await File(source).delete();
  }
}

/// Lists the files under [dir] as POSIX paths relative to it. Empty if [dir] is missing.
Future<List<String>> listFilesRelative(String dir) async {
  if (!await Directory(dir).exists()) return [];

  return [
    await for (final entity in Directory(dir).list(recursive: true, followLinks: false))
      if (entity is File) p.split(p.relative(entity.path, from: dir)).join('/'),
  ];
}

/// Deletes the empty directories below [dir], deepest first, then [dir] itself
/// if it ends up empty and [includeSelf] is set.
Future<void> removeEmptyDirectories(String dir, {bool includeSelf = false}) async {
  if (!await Directory(dir).exists()) return;

  final subdirectories = [
    await for (final entity in Directory(dir).list(recursive: true, followLinks: false))
      if (entity is Directory) entity.path,
  ]..sort((a, b) => b.length.compareTo(a.length));

  for (final path in [...subdirectories, if (includeSelf) dir]) {
    if (await Directory(path).list().isEmpty) await Directory(path).delete();
  }
}
