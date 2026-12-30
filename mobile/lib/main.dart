import 'package:app_links/app_links.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:papilio/app.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/library.dart';
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final links = AppLinks().uriLinkStream; // at once, or the first link is missed
  final library = Library(disk: Disk(await getApplicationSupportDirectory()), keys: _Keychain());
  runApp(PapilioApp(library: library, links: links));
}

class _Keychain implements KeyBox {
  static const _box = FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device));
  static const _name = 'pairing';

  @override
  Future<String?> read() => _box.read(key: _name);
  @override
  Future<void> write(String value) => _box.write(key: _name, value: value);
  @override
  Future<void> clear() => _box.delete(key: _name);
}
