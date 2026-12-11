/// First 7 characters of a commit SHA, as Git shows it.
String shortSha(String sha) => sha.length <= 7 ? sha : sha.substring(0, 7);

/// Replaces control characters (ANSI/OSC escapes, NUL, DEL, C1) with `?` so
/// text from a downloaded repository cannot drive the user's terminal.
String sanitizeForTerminal(String value) => value.replaceAll(RegExp(r'[\x00-\x08\x0b-\x1f\x7f-\x9f]'), '?');

/// Local `yyyy-MM-dd HH:mm`.
String formatTimestamp(DateTime value) {
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}
