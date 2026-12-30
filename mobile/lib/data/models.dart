import 'package:papilio/data/blocks.dart';
import 'package:papilio/wings/wing.dart';

typedef Json = Map<String, dynamic>;

/// One article as the lists carry it. Keeps the server's own JSON, so what is
/// written to disk is what came, unknown fields included.
class Piece {
  Piece(this.json) : wing = Wing.fromJson(json['wing'] as Json);

  final Json json;
  final Wing wing;

  String get id => json['id'] as String;
  String get kind => json['kind'] as String? ?? 'blog';
  String get source => json['source'] as String? ?? '';
  String get title => json['title'] as String? ?? '';
  List<String> get authors => [for (final a in json['authors'] as List? ?? const []) '$a'];
  DateTime? get date => DateTime.tryParse(json['date'] as String? ?? '');
  String get url => json['url'] as String? ?? '';
  /// Null when the source names no date; with [monthOnly] the day in it means nothing.
  bool get monthOnly => json['date_by'] == 'month';

  /// One sentence of the piece itself, never to be changed, and the numbers
  /// of characters after which it may be cut.
  String? get line => switch (json['line']) { final String s when s.trim().isNotEmpty => s, _ => null };
  List<int> get cuts => [for (final c in json['cuts'] as List? ?? const []) if (c is num) c.round()];
  bool get far => json['far'] == true;
  bool get read => json['read'] == true;
  String? get vote => json['vote'] as String?;

  /// Where he stopped last: the block (or page) that stood at the top.
  int? get place => (json['place'] as num?)?.round();
  String get text => json['text'] as String? ?? 'link';
  String? get rev => json['rev'] as String?;
  bool get isPaper => kind == 'arxiv';

  /// "13 pages" for papers, "29 min" for prose and for papers whose pages are
  /// not known, empty when nothing is known.
  String get length {
    final pages = _count('pages'), minutes = _count('minutes');
    if (isPaper && pages != null) return '$pages ${pages == 1 ? 'page' : 'pages'}';
    return minutes == null ? '' : '$minutes min';
  }

  int? _count(String name) {
    final n = (json[name] as num?)?.round();
    return n == null || n < 1 ? null : n;
  }

  /// "arXiv · 13 pages"
  String get meta => [source, length].where((s) => s.isNotEmpty).join(' · ');

  /// The furthest point he reached, in percent.
  int get progress => (json['progress'] as num?)?.round() ?? 0;

  /// "40 %" for an article begun and not finished, else null.
  String? get begun => vote == 'no' || progress < 1 || progress > 99 ? null : '$progress %';

  Piece having({required bool read, required String? vote, required int? place, required int progress}) =>
      Piece({...json, 'read': read, 'vote': vote, 'place': place, 'progress': progress});
}

/// A piece with its text, as `GET /pieces/{id}` gives it. After a 410 only
/// what the lists know and the link are left.
class FullPiece extends Piece {
  FullPiece(super.json);

  bool get gone => json['gone'] == true;
  /// With its formulas when the server sends them, else the plain words.
  late final Inline abstract = switch (parseInline(json['abstract_t'])) {
    final runs when runs.isNotEmpty => runs,
    _ => switch (json['abstract']) {
        final String s when s.trim().isNotEmpty => [Run(s)],
        _ => const [],
      },
  };
  String? get pdf => json['pdf'] as String?;
  List<String> get images => [for (final i in json['images'] as List? ?? const []) '$i'];
  late final List<Block> body = parseBlocks(json['body'], at: _places);

  final List<int> _places = [];

  /// For each of [body] its index in the server's list, which may hold blocks
  /// this app does not know.
  List<int> get places {
    body; // reading it fills them
    return _places;
  }
}

class Morning {
  const Morning({required this.date, required this.today, required this.ready, required this.readyAt, required this.note, required this.items, required this.came, required this.far});

  final DateTime? date;
  final DateTime? today;
  final bool ready;
  final DateTime? readyAt;

  /// The server's own line for a late morning, shown as it is.
  final String? note;
  final List<Piece> items;

  /// How many came that morning, and how many of them from far away. Sweeping
  /// titles away changes neither.
  final int came, far;
}

class Learned {
  const Learned(this.subject, {required this.less});
  final String subject;
  final bool less;
}
