import 'dart:convert';

import 'package:http/http.dart' as http;

import '../db/models.dart';
import 'prep_filter.dart';

/// Partidas presenciais: base FIDE e transmissões do Lichess.
const kOtbUa = 'ChessBookcase (Android app; github.com/Gustavoksbr/chess-bookcase)';

class FidePlayer {
  FidePlayer({
    required this.id,
    required this.name,
    this.title = '',
    this.federation = '',
    this.year,
    this.standard,
    this.rapid,
    this.blitz,
    this.inactive = false,
  });

  final int id;
  final String name;
  final String title;
  final String federation;
  final int? year;
  final int? standard;
  final int? rapid;
  final int? blitz;
  final bool inactive;

  factory FidePlayer.fromJson(Map<String, dynamic> j) => FidePlayer(
        id: (j['id'] as num).toInt(),
        name: '${j['name'] ?? ''}',
        title: '${j['title'] ?? ''}',
        federation: '${j['federation'] ?? ''}',
        year: (j['year'] as num?)?.toInt(),
        standard: (j['standard'] as num?)?.toInt(),
        rapid: (j['rapid'] as num?)?.toInt(),
        blitz: (j['blitz'] as num?)?.toInt(),
        inactive: j['inactive'] != null && j['inactive'] != 0 && j['inactive'] != false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (title.isNotEmpty) 'title': title,
        'federation': federation,
        'year': year,
        'standard': standard,
        'rapid': rapid,
        'blitz': blitz,
        if (inactive) 'inactive': 1,
      };

  /// "Clássico 1850 · Rápido 1790 · Blitz —"
  String get ratingsLine => [
        'Clássico ${standard ?? '—'}',
        'Rápido ${rapid ?? '—'}',
        'Blitz ${blitz ?? '—'}',
      ].join(' · ');

  String get subtitle => [
        if (title.isNotEmpty) title,
        if (federation.isNotEmpty) federation,
        if (year != null && year! > 0) 'nasc. $year',
        'FIDE $id',
        if (inactive) 'inativo',
      ].join(' · ');
}

/// Ficha FIDE gravada na pasta do oponente.
FidePlayer? folderFide(Folder f) {
  final j = folderMeta(f)['fide'];
  return j is Map<String, dynamic> ? FidePlayer.fromJson(j) : null;
}

void setFolderFide(Folder f, FidePlayer? p) {
  final m = folderMeta(f);
  if (p == null) {
    m.remove('fide');
  } else {
    m['fide'] = p.toJson();
  }
  setFolderMeta(f, m);
}

Future<String> _get(Uri uri, {http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c.get(uri, headers: {'User-Agent': kOtbUa}).timeout(const Duration(seconds: 30));
    if (r.statusCode == 404) throw Exception('não encontrado');
    if (r.statusCode == 429) throw Exception('muitas requisições, tente daqui a pouco');
    if (r.statusCode != 200) throw Exception('erro ${r.statusCode}');
    return utf8.decode(r.bodyBytes, allowMalformed: true);
  } finally {
    if (client == null) c.close();
  }
}

/// Busca na base FIDE (pelo Lichess): por ID, se for número; senão por nome.
Future<List<FidePlayer>> searchFide(String query) async {
  final q = query.trim();
  if (q.isEmpty) return [];
  if (RegExp(r'^\d{4,10}$').hasMatch(q)) {
    try {
      return [await getFide(int.parse(q))];
    } catch (_) {
      return [];
    }
  }
  final body = await _get(Uri.https('lichess.org', '/api/fide/player', {'q': q}));
  final list = jsonDecode(body);
  if (list is! List) return [];
  return [for (final e in list) if (e is Map<String, dynamic>) FidePlayer.fromJson(e)];
}

Future<FidePlayer> getFide(int id) async =>
    FidePlayer.fromJson(jsonDecode(await _get(Uri.https('lichess.org', '/api/fide/player/$id'))) as Map<String, dynamic>);

/// Histórico de rating: lista (ano, mês, rating) por ritmo.
Future<Map<String, List<(int, int, int)>>> fideHistory(int id) async {
  final j = jsonDecode(await _get(Uri.https('lichess.org', '/api/fide/player/$id/ratings'))) as Map;
  List<(int, int, int)> decode(Object? v) {
    if (v is! List) return [];
    final out = [
      for (final n in v)
        if (n is num) (n ~/ 1000000, (n ~/ 10000) % 100, (n % 10000).toInt())
    ]..sort((a, b) => (a.$1 * 100 + a.$2).compareTo(b.$1 * 100 + b.$2));
    return out;
  }

  return {'standard': decode(j['standard']), 'rapid': decode(j['rapid']), 'blitz': decode(j['blitz'])};
}

class BroadcastTour {
  BroadcastTour(this.id, this.name, this.date);
  final String id;
  final String name;
  final DateTime? date;
}

/// Procura transmissões oficiais recentes do Lichess por texto (ex.: nome do jogador ou do torneio).
Future<List<BroadcastTour>> searchBroadcasts(String query) async {
  final body = await _get(Uri.https('lichess.org', '/api/broadcast/search', {'q': query.trim()}));
  final j = jsonDecode(body);
  final results = j is Map ? j['currentPageResults'] : null;
  if (results is! List) return [];
  final out = <BroadcastTour>[];
  for (final r in results) {
    final t = r is Map ? r['tour'] : null;
    if (t is! Map || t['id'] == null) continue;
    final dates = t['dates'];
    final d = dates is List && dates.isNotEmpty && dates.first is num
        ? DateTime.fromMillisecondsSinceEpoch((dates.first as num).toInt())
        : null;
    out.add(BroadcastTour('${t['id']}', '${t['name'] ?? t['id']}', d));
  }
  return out;
}

/// Link de transmissão do Lichess → ID do torneio (8 letras).
/// Aceita o link do torneio (/broadcast/slug/ID) e o de uma rodada (/broadcast/slug/rodada/ID).
Future<BroadcastTour?> resolveBroadcastLink(String link) async {
  final uri = Uri.tryParse(link.trim());
  if (uri == null || !uri.host.contains('lichess.org')) return null;
  final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final i = seg.indexOf('broadcast');
  if (i < 0) return null;
  final rest = seg.sublist(i + 1);
  final idRe = RegExp(r'^[A-Za-z0-9]{8}$');
  if (rest.length == 2 && idRe.hasMatch(rest[1])) {
    return BroadcastTour(rest[1], rest[0].replaceAll('-', ' '), null);
  }
  if (rest.length >= 3 && idRe.hasMatch(rest[2])) {
    // rodada: pergunta ao Lichess de qual torneio ela é
    final j = jsonDecode(await _get(Uri.https('lichess.org', '/api/broadcast/${rest[0]}/${rest[1]}/${rest[2]}')));
    final t = j is Map ? j['tour'] : null;
    if (t is Map && t['id'] != null) return BroadcastTour('${t['id']}', '${t['name'] ?? rest[0]}', null);
  }
  return null;
}

Future<String> broadcastPgn(String tourId, http.Client c) =>
    _get(Uri.https('lichess.org', '/api/broadcast/$tourId.pgn'), client: c);

String _norm(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüçñÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ';
  const to = 'aaaaaeeeeiiiiooooouuuucnAAAAAEEEEIIIIOOOOOUUUUCN';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().toLowerCase();
}

Set<String> _tokens(String name) =>
    _norm(name).split(RegExp(r'[^a-z]+')).where((t) => t.length >= 2 && !const {'de', 'da', 'do', 'dos', 'das'}.contains(t)).toSet();

/// O nome da partida parece ser o do jogador FIDE? ("Silva, Joao Pedro" × "Joao P. Silva")
bool sameName(String pgnName, String fideName) {
  final a = _tokens(pgnName), b = _tokens(fideName);
  if (a.isEmpty || b.isEmpty) return false;
  final common = a.intersection(b).length;
  return common >= 2 || (common == 1 && b.length == 1);
}

final _tagRe = RegExp(r'^\[(\w+)\s+"((?:[^"\\]|\\.)*)"\]', multiLine: true);

/// De que lado o jogador está nesta partida (pelo ID FIDE; se a partida não tiver, pelo nome).
String otbSide(String pgn, int fideId, String fideName) {
  final tags = {for (final m in _tagRe.allMatches(pgn)) m.group(1)!: m.group(2)!};
  final id = '$fideId';
  if (tags['WhiteFideId'] == id) return 'white';
  if (tags['BlackFideId'] == id) return 'black';
  bool known(String? s) => s != null && s.isNotEmpty && s != '0';
  // sem ID na partida (ou ID zerado): confere pelo nome, só do lado que não tem ID
  if (!known(tags['WhiteFideId']) && sameName(tags['White'] ?? '', fideName)) return 'white';
  if (!known(tags['BlackFideId']) && sameName(tags['Black'] ?? '', fideName)) return 'black';
  return '';
}
