// The app on a stand: a server made of fixtures, a phone of a chosen size.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:papilio/app.dart';
import 'package:papilio/data/disk.dart';
import 'package:papilio/data/library.dart';
import 'package:papilio/data/models.dart';
import 'package:papilio/data/phone.dart';
import 'package:pdfrx/pdfrx.dart';

import 'school.dart';

class Box implements KeyBox {
  Box([this.value]);
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
  @override
  Future<void> clear() async => value = null;
}

/// A disk that can be full.
class FullDisk extends Disk {
  FullDisk(super.root);
  bool full = false;

  @override
  void writeBytes(String name, List<int> bytes) {
    if (full) throw FileSystemException('No space left on device', name);
    super.writeBytes(name, bytes);
  }
}

/// A phone whose time a test moves by hand.
class TestPhone implements Phone {
  DateTime time = DateTime.utc(2026, 12, 28, 5);
  Duration run = Duration.zero;
  @override
  String? zone = 'Europe/Istanbul';
  @override
  Duration offset = const Duration(hours: 3);

  /// Whether the forward clock runs on while the phone sleeps. Phones differ.
  bool runsAsleep = true;

  void pass(Duration d, {bool asleep = false}) {
    time = time.add(d);
    if (!asleep || runsAsleep) run += d;
  }

  @override
  DateTime now() => time;
  @override
  Duration ticks() => run;
  @override
  Future<void> lookUpZone() async {}

  bool wifi = true;
  @override
  Future<bool> onWifi() async => wifi;

  /// What was given to the phone's sheet: the file's name and what is in it.
  final handed = <({String name, String text})>[];
  @override
  Future<void> hand(File file, {Rect? from}) async => handed.add((name: file.uri.pathSegments.last, text: file.readAsStringSync()));
}

/// A phone that lives in the time of a widget test: pump moves it on.
class StagePhone extends TestPhone {
  StagePhone(this._t) : _born = _t.binding.clock.now();
  final WidgetTester _t;
  final DateTime _born;

  @override
  DateTime now() => DateTime.utc(2026, 12, 25, 3).add(ticks()); // six in Istanbul
  @override
  Duration ticks() => _t.binding.clock.now().difference(_born);
}

final paired = jsonEncode({'base': 'https://p.example', 'token': 't'});

Json fixture(String name, [String folder = 'test/fixtures']) => jsonDecode(File('$folder/$name.json').readAsStringSync()) as Json;

/// Answers from fixtures and takes every event.
class Stage {
  Stage({this.folder = 'test/fixtures'})
      : morning = fixture('morning', folder),
        pieces = {for (final n in ['paper', 'essay']) fixture(n, folder)['id'] as String: fixture(n, folder)};

  final String folder;
  Json morning, garden = {'flowers': [], 'learned': [], 'check': null};
  final Map<String, Json> pieces;
  final List<Json> events = [], visits = [], seen = [];
  String? pdf = 'test/fixtures/forty.pdf';
  late Library library;
  late FullDisk disk;
  bool up = true;

  /// How long a text or a PDF takes to come.
  Duration wait = Duration.zero;

  /// The questions that reached the server, and what it says to one: the lines
  /// of its answer, all at once. While [hold] is open, no line comes.
  final List<Json> asked = [];
  List<Json> Function(Json question) answer = (_) => const [];
  Completer<void>? hold;

  /// With this the server takes no question: its status and its own words.
  (int, Json)? refuse;

  /// The conversations the server keeps, by piece.
  final Map<String, List<Json>> asks = {};

  List<Json> get items => (morning['items'] as List).cast<Json>();

  /// The lessons have a server of their own.
  final school = School();
  late final http.Client client = Both(_rest, school);

  late final _rest = MockClient((r) async {
    if (!up) throw const SocketException('no connection');
    http.Response json(Object j, [int status = 200]) =>
        http.Response(jsonEncode(j), status, headers: {'content-type': 'application/json; charset=utf-8'});
    final path = r.url.path;
    if (path == '/v1/morning') return json(morning);
    if (path == '/v1/garden') return json(garden);
    if (path == '/v1/events') {
      final e = ((jsonDecode(r.body) as Json)['events'] as List).cast<Json>();
      events.addAll(e);
      for (final x in e.where((x) => x['type'] == 'subject')) {
        for (final l in (garden['learned'] as List).cast<Json>()) {
          if (l['subject'] == x['subject']) l['less'] = x['value'] == 'less';
        }
      }
      return json({'accepted': [for (final x in e) x['id']], 'rejected': []});
    }
    if (path == '/v1/history') {
      final j = jsonDecode(r.body) as Json, v = (j['visits'] as List).cast<Json>(), s = (j['seen'] as List).cast<Json>();
      visits.addAll(v);
      seen.addAll(s);
      return json({'accepted': [for (final x in v) x['id'], for (final x in s) '${x['morning']}/${x['piece']}'], 'rejected': []});
    }
    if (path.startsWith('/v1/media/')) {
      final f = File('$folder/media/${r.url.pathSegments.last}');
      return f.existsSync() ? http.Response.bytes(f.readAsBytesSync(), 200) : json({'error': {'code': 'not_found'}}, 404);
    }
    if (path == '/v1/ask') {
      if (refuse case (final int status, final Json error)) return json({'error': error}, status);
      final q = jsonDecode(r.body) as Json;
      asked.add(q);
      await hold?.future;
      return http.Response.bytes(utf8.encode([for (final l in answer(q)) '${jsonEncode(l)}\n'].join()), 200);
    }
    if (path.endsWith('/asks')) return json({'asks': asks[r.url.pathSegments[2]] ?? []});
    if (path.startsWith('/v1/pieces/') && wait > Duration.zero) await Future<void>.delayed(wait);
    if (path.endsWith('/pdf')) return pdf == null ? json({'error': {'code': 'source_down'}}, 502) : http.Response.bytes(File(pdf!).readAsBytesSync(), 200);
    final p = pieces[r.url.pathSegments.last];
    return p == null ? json({'error': {'code': 'not_found'}}, 404) : json(p);
  });

  Future<void> show(
    WidgetTester t, {
    Size size = const Size(390, 844),
    double text = 1,
    bool paired_ = true,
    EdgeInsets inset = EdgeInsets.zero,
  }) async {
    final dir = Directory.systemTemp.createTempSync('papilio');
    t.view
      ..physicalSize = size * 2
      ..devicePixelRatio = 2
      ..padding = FakeViewPadding(top: inset.top * 2, bottom: inset.bottom * 2)
      ..viewPadding = FakeViewPadding(top: inset.top * 2, bottom: inset.bottom * 2);
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => dir.deleteSync(recursive: true));
    library = Library(disk: disk = FullDisk(dir), keys: Box(paired_ ? paired : null), client: client, phone: StagePhone(t));
    addTearDown(library.dispose);
    await t.pumpWidget(PapilioApp(library: library));
    await t.pumpAndSettle();
  }
}

/// Back to the list, by the word at the top or, from further down, by the edge.
Future<void> leave(WidgetTester t) async {
  t.state<NavigatorState>(find.byType(Navigator)).pop();
  await t.pumpAndSettle();
}

Future<void> open(WidgetTester t, String title) async {
  final row = find.text(title);
  if (t.getCenter(row).dy > t.view.physicalSize.height / 2 - 80) await t.ensureVisible(row);
  await t.pumpAndSettle();
  await t.tap(row);
  await t.pumpAndSettle();
}

ScrollPosition article(WidgetTester t) =>
    t.state<ScrollableState>(find.descendant(of: find.byType(SelectionArea), matching: find.byType(Scrollable)).first).position;

/// Scrolls the article to its end, a lazy list growing as it goes.
Future<void> toEnd(WidgetTester t) async {
  final s = article(t);
  for (var last = -1.0; s.pixels != last;) {
    last = s.pixels;
    s.jumpTo(s.maxScrollExtent);
    await t.pumpAndSettle();
  }
}

/// Scrolls the article until [what] is built, then to [from] below the top.
Future<void> bring(WidgetTester t, Finder what, {double from = 80}) async {
  final s = article(t);
  while (what.evaluate().isEmpty && s.pixels < s.maxScrollExtent) {
    s.jumpTo(s.pixels + 500);
    await t.pump();
  }
  s.jumpTo((s.pixels + t.getTopLeft(what.first).dy - from).clamp(0, s.maxScrollExtent));
  await t.pumpAndSettle();
}

Future<void> picture(WidgetTester t, String name) async {
  // pictures decode outside the test's own clock
  await t.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await t.pumpAndSettle();
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
}

/// Lets the PDF library, which works outside the test's clock, open the file and
/// draw the pages on screen.
Future<void> pages(WidgetTester t, {bool once = false}) async {
  for (var i = 0; i < (once ? 1 : 100); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump();
    final views = find.byType(PdfPageView).evaluate();
    if (views.isNotEmpty && find.descendant(of: find.byType(PdfPageView), matching: find.byType(RawImage)).evaluate().length >= views.length) return;
  }
  if (!once) fail('the pages were never drawn');
}

Future<void> loadFonts() async {
  Pdfrx.cacheDirectoryPath = Directory.systemTemp.path; // the phone's own is not there in a test
  Future<ByteData> file(String p) async => ByteData.sublistView(await File(p).readAsBytes());
  await (FontLoader('Jost')..addFont(file('assets/fonts/Jost.ttf'))).load();
  await (FontLoader('Literata')
        ..addFont(file('assets/fonts/Literata.ttf'))
        ..addFont(file('assets/fonts/Literata-Italic.ttf')))
      .load();
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final f in manifest.cast<Json>().where((f) => '${f['family']}'.contains('KaTeX'))) {
    final l = FontLoader(f['family'] as String);
    for (final a in (f['fonts'] as List).cast<Json>()) {
      l.addFont(rootBundle.load(a['asset'] as String));
    }
    await l.load();
  }
  // stands in for the phone's Menlo
  const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
  if (File(mono).existsSync()) await (FontLoader('Menlo')..addFont(file(mono))).load();
}
