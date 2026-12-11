import 'dart:convert';

import 'package:claude_sync/src/downloader/git_blob_sha.dart';
import 'package:test/test.dart';

void main() {
  test('matches git hash-object', () {
    // printf 'hello\n' | git hash-object --stdin
    expect(gitBlobSha(utf8.encode('hello\n')), 'ce013625030ba8dba906f756967f9e9ca394464a');
    // git hash-object of an empty file
    expect(gitBlobSha([]), 'e69de29bb2d1d6434b8b29ae775ad8c2e48c5391');
  });
}
