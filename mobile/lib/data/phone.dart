import 'dart:async';
import 'dart:io' show File;
import 'dart:ui' show Rect;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:share_plus/share_plus.dart';

/// What the app asks of the phone. Tests put their own in its place.
abstract class Phone {
  /// The time of day, for writing down when something was.
  DateTime now();

  /// How far his clock is from UTC at this moment.
  Duration get offset;

  /// A clock that only runs forward, for measuring how long.
  Duration ticks();

  /// "Europe/Istanbul". Null until it is known.
  String? get zone;

  /// Asks for the zone again: he may have travelled.
  Future<void> lookUpZone();

  /// Whether what is loaded now costs him nothing.
  Future<bool> onWifi();

  /// Gives a file to the phone's own sheet, where he says where it goes
  /// (Files, AirDrop, Mail). [from] is the place on the screen he asked at.
  Future<void> hand(File file, {Rect? from});
}

class ThisPhone implements Phone {
  final _watch = Stopwatch()..start();
  String? _zone;

  @override
  DateTime now() => DateTime.now();
  @override
  Duration get offset => DateTime.now().timeZoneOffset;
  @override
  Duration ticks() => _watch.elapsed;
  @override
  String? get zone => _zone;

  @override
  Future<void> lookUpZone() async {
    try {
      _zone = (await FlutterTimezone.getLocalTimezone()).identifier;
    } catch (_) {} // the record then goes without a name, its offset is still there
  }

  @override
  Future<bool> onWifi() async {
    try {
      final now = await Connectivity().checkConnectivity();
      return now.contains(ConnectivityResult.wifi) || now.contains(ConnectivityResult.ethernet);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> hand(File file, {Rect? from}) async {
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], sharePositionOrigin: from));
    } catch (_) {} // no sheet to give it to
  }
}

/// "2026-12-28T08:12:09+03:00": the time on his clock, with its offset.
String stamp(DateTime t, Duration o) {
  final there = t.toUtc().add(o), m = o.inMinutes.abs();
  String two(int n) => '$n'.padLeft(2, '0');
  return '${there.toIso8601String().substring(0, 19)}${o.isNegative ? '-' : '+'}${two(m ~/ 60)}:${two(m % 60)}';
}
