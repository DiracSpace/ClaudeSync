/// First 7 characters of a commit SHA, as Git shows it.
String shortSha(String sha) => sha.length <= 7 ? sha : sha.substring(0, 7);

/// Makes one line of text from a downloaded repository safe to print: control
/// characters (ANSI/OSC escapes, NUL, newlines, DEL, C1) become `?` and tabs
/// become spaces, so it can neither drive the terminal nor forge extra lines.
String sanitizeForTerminal(String value) =>
    value.replaceAll('\t', ' ').replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]'), '?');

/// Local `yyyy-MM-dd HH:mm`.
String formatTimestamp(DateTime value) {
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}
