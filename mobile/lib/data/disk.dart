import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Plain files in one folder. Everything here is small and read rarely, so the
/// calls are synchronous: a vote is on disk before the screen answers the tap.
class Disk {
  Disk(this.root) {
    root.createSync(recursive: true);
  }

  final Directory root;

  File file(String name) => File('${root.path}/$name');
  bool has(String name) => file(name).existsSync();

  /// A name from the server (an id, a path) as one safe file name.
  static String safe(String s) => Uri.encodeComponent(s);

  Object? json(String name) {
    try {
      return jsonDecode(file(name).readAsStringSync());
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  void writeJson(String name, Object? value) => writeBytes(name, utf8.encode(jsonEncode(value)));

  Uint8List? bytes(String name) {
    try {
      return file(name).readAsBytesSync();
    } on FileSystemException {
      return null;
    }
  }

  /// Written beside and then renamed, so a file is always whole.
  void writeBytes(String name, List<int> bytes) {
    final to = file(name);
    to.parent.createSync(recursive: true);
    File('${to.path}.new')
      ..writeAsBytesSync(bytes, flush: true)
      ..renameSync(to.path);
  }

  List<String> names(String folder) {
    final d = Directory('${root.path}/$folder');
    return d.existsSync() ? [for (final f in d.listSync()) f.uri.pathSegments.last] : const [];
  }

  void delete(String name) {
    if (has(name)) file(name).deleteSync();
  }
}
