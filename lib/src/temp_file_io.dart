import 'dart:io';

Future<String> newTempPath(String extension) async {
  final dir = await Directory.systemTemp.createTemp('blob_editor');
  return '${dir.path}/media$extension';
}

/// Deletes a file made at [newTempPath], and its folder.
Future<void> deleteTempFile(String path) async {
  try {
    await File(path).parent.delete(recursive: true);
  } on FileSystemException {
    // Already gone.
  }
}
