/// A failure the user can act on; printed without a stack trace.
class OpenPushError implements Exception {
  const OpenPushError(this.message);
  final String message;
  @override
  String toString() => message;
}
