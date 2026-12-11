/// An expected failure (bad input, missing state, integrity check) whose
/// message is shown to the user as-is.
final class ClaudeSyncException implements Exception {
  const ClaudeSyncException(this.message);

  final String message;

  @override
  String toString() => message;
}
