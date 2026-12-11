import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The SHA Git assigns to a blob: `sha1("blob <length>\0" + content)`.
/// Matches the `sha` the Trees API reports for each file, so local copies
/// can be compared with the remote without downloading them.
String gitBlobSha(List<int> bytes) {
  final builder = BytesBuilder(copy: false)
    ..add(utf8.encode('blob ${bytes.length}\x00'))
    ..add(bytes);
  return sha1.convert(builder.takeBytes()).toString();
}

/// [gitBlobSha] of a file on disk, or null if it does not exist.
Future<String?> gitBlobShaOfFile(String path) async {
  final file = File(path);
  if (!await file.exists()) return null;
  return gitBlobSha(await file.readAsBytes());
}
