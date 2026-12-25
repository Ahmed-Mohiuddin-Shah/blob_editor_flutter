/// An error whose [message] is written for the person using the editor.
///
/// Throw it from `onExport` to show your own message; any other error shows a general one.
class BlobEditorException implements Exception {
  const BlobEditorException(this.message);
  final String message;

  @override
  String toString() => message;
}

String messageFor(Object error, String fallback) =>
    error is BlobEditorException ? error.message : fallback;
