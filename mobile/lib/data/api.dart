import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:papilio/data/models.dart';

/// Where the server is and the key to it. Comes with the pairing link.
class Pairing {
  const Pairing(this.base, this.token);
  final String base, token;
}

/// An answer that is not a success. [code] is API.md's error code.
class ApiError implements Exception {
  const ApiError(this.status, this.code, [this.piece, this.message]);
  final int status;
  final String code;

  /// With 410: what is left of the piece.
  final Json? piece;

  /// The server's own words, where they are meant to be shown.
  final String? message;

  @override
  String toString() => 'ApiError $status $code';
}

typedef Answer = ({Json? json, String? etag});
typedef Taken = ({Set<String> accepted, Set<String> rejected});

class ApiClient {
  ApiClient(this.pairing, this._http);

  final Pairing pairing;
  final http.Client _http;

  static const _wait = Duration(seconds: 25);

  Map<String, String> get _key => {'authorization': 'Bearer ${pairing.token}'};

  /// Paths come from the server too; the key must never leave for another host.
  Uri _url(String path) {
    if (!path.startsWith('/') || path.startsWith('//')) throw const ApiError(0, 'bad_path');
    return Uri.parse('${pairing.base}$path');
  }

  /// `json` is null when nothing changed since [etag] (304).
  Future<Answer> get(String path, {String? etag}) async {
    final r = await _http.get(_url(path), headers: {..._key, 'if-none-match': ?etag}).timeout(_wait);
    if (r.statusCode == 304) return (json: null, etag: etag);
    return (json: _read(r), etag: r.headers['etag']);
  }

  Future<Uint8List> bytes(String path) async {
    final r = await _http.get(_url(path), headers: _key).timeout(const Duration(minutes: 2));
    if (r.statusCode != 200) _read(r);
    return r.bodyBytes;
  }

  /// The ids the server is done with, taken or refused.
  Future<Taken> events(List<Json> events) => _give('/v1/events', {'events': events});

  /// The same for visits and seen titles.
  Future<Taken> history({required List<Json> visits, required List<Json> seen}) => _give('/v1/history', {'visits': visits, 'seen': seen});

  Future<Taken> _give(String path, Json what) async {
    final r = await _http
        .post(_url(path), headers: {..._key, 'content-type': 'application/json'}, body: jsonEncode(what))
        .timeout(_wait);
    final j = _read(r);
    return (
      accepted: {for (final id in j['accepted'] as List? ?? const []) '$id'},
      rejected: {for (final e in j['rejected'] as List? ?? const []) '${(e as Map)['id']}'},
    );
  }

  /// His question. The answer comes line by line as it is written; the future is
  /// there once the server has taken the question.
  Future<Stream<Json>> ask(Json question) => lines('/v1/ask', body: question);

  /// An answer that comes as one JSON object per line. With a [body] it is
  /// sent, without one only asked for. The future is there once the server has
  /// taken the call; what it refuses is thrown before.
  Future<Stream<Json>> lines(String path, {Json? body}) async {
    const long = Duration(seconds: 90);
    final r = http.Request(body == null ? 'GET' : 'POST', _url(path))
      ..headers.addAll({..._key, if (body != null) 'content-type': 'application/json', 'accept-encoding': 'identity'});
    if (body != null) r.body = jsonEncode(body);
    final a = await _http.send(r).timeout(long);
    if (a.statusCode != 200) {
      _read(await http.Response.fromStream(a).timeout(_wait));
      throw ApiError(a.statusCode, 'unreadable');
    }
    return a.stream
        .timeout(long)
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .where((l) => l.trim().isNotEmpty)
        .map((l) => jsonDecode(l) as Json);
  }

  static Future<Pairing> pair(http.Client client, String base, String code, String device) async {
    final r = await client
        .post(Uri.parse('$base/v1/pair'),
            headers: {'content-type': 'application/json'}, body: jsonEncode({'code': code, 'device': device}))
        .timeout(_wait);
    return Pairing(base, _read(r)['token'] as String);
  }

  static Json _read(http.Response r) {
    Json? body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes)) as Json;
    } on FormatException {
      body = null;
    } on TypeError {
      body = null;
    }
    if (r.statusCode >= 200 && r.statusCode < 300 && body != null) return body;
    final e = body?['error'];
    throw ApiError(r.statusCode, e is Map ? '${e['code']}' : 'unreadable', e is Map ? e['piece'] as Json? : null, e is Map ? e['message'] as String? : null);
  }
}

/// Reads `papilio://pair?base=..&code=..`, and also the web link he was sent
/// (`https://host/open#code`), in case that is what he pastes.
({String base, String code})? readPairingLink(String text) {
  final u = Uri.tryParse(text.trim());
  if (u == null) return null;
  if (u.scheme == 'papilio' && u.host == 'pair') {
    final base = cleanBase(u.queryParameters['base'] ?? ''), code = u.queryParameters['code'] ?? '';
    return base == null || code.isEmpty ? null : (base: base, code: code);
  }
  if (u.hasFragment && u.fragment.isNotEmpty && u.path.endsWith('/open')) {
    final base = cleanBase(text.trim().split('/open#').first);
    return base == null ? null : (base: base, code: u.fragment);
  }
  return null;
}

/// The base address without a slash at the end; null unless it is https (or
/// this very machine, for tests on a simulator).
String? cleanBase(String text) {
  var s = text.trim().replaceFirst(RegExp(r'/+$'), '');
  if (s.isNotEmpty && !s.contains('://')) s = 'https://$s';
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty || u.hasQuery || u.hasFragment || u.userInfo.isNotEmpty) return null;
  final here = u.host == 'localhost' || u.host == '127.0.0.1';
  return u.scheme == 'https' || (u.scheme == 'http' && here) ? s : null;
}
