import 'dart:convert';

import 'package:http/http.dart' as http;
import 'i18n.dart';

/// Partidas baixadas da internet, prontas para importar.
class OnlineGames {
  OnlineGames({required this.title, required this.pgn, required this.count, this.myNames = const []});

  /// Nome sugerido para a pasta (coleção, estudo ou usuário).
  final String title;
  final String pgn;
  final int count;

  /// Nomes que identificam quem usa o app (ex.: usuário importado).
  final List<String> myNames;
}

class ImportException implements Exception {
  ImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

enum OnlineSource { chesscom, lichess }

/// Importa partidas do Chess.com e do Lichess.
///
/// Aceita:
/// - coleção da biblioteca do Chess.com (link de "Game Collections" ou chess.com/c/…);
/// - usuário do Chess.com (últimas partidas, pela API pública);
/// - estudo ou capítulo do Lichess (lichess.org/study/…);
/// - partida do Lichess (lichess.org/abcd1234);
/// - usuário do Lichess (últimas partidas).
class OnlineImporter {
  OnlineImporter({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _ua = 'Rookcase/0.3 (Android app; github.com/Gustavoksbr/chess-bookcase)';
  static final _uuid = RegExp(r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}');

  void close() => _client.close();

  /// [input] pode ser um link ou um nome de usuário (nesse caso usa [userSource]).
  Future<OnlineGames> fetch(String input, {OnlineSource userSource = OnlineSource.chesscom, int maxGames = 20}) async {
    final text = input.trim();
    if (text.isEmpty) throw ImportException('Cole um link ou digite um usuário.');
    final uri = _asUri(text);
    if (uri == null) {
      final user = text.replaceFirst('@', '');
      if (!RegExp(r'^[A-Za-z0-9_-]{2,30}$').hasMatch(user)) {
        throw ImportException('Não reconheci esse link ou usuário.');
      }
      return userSource == OnlineSource.chesscom ? _chesscomUser(user, maxGames) : _lichessUser(user, maxGames);
    }
    final host = uri.host.toLowerCase();
    final seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (host.endsWith('chess.com')) {
      if (seg.isNotEmpty && seg.first == 'member' && seg.length > 1) return _chesscomUser(seg[1], maxGames);
      if (seg.contains('collection') || seg.contains('collections') || (seg.isNotEmpty && seg.first == 'c')) {
        return _chesscomCollection(uri);
      }
      if (seg.contains('game')) {
        throw ImportException(
            'Partidas avulsas do Chess.com ainda não são suportadas. Use o link de uma coleção da biblioteca '
            'ou o seu nome de usuário.');
      }
      throw ImportException('Link do Chess.com não reconhecido. Use o link de uma coleção (Game Collections).');
    }
    if (host.endsWith('lichess.org')) {
      if (seg.isNotEmpty && seg.first == 'study' && seg.length > 1) {
        return _lichessStudy(seg[1], seg.length > 2 ? seg[2] : null);
      }
      if (seg.isNotEmpty && seg.first == '@' && seg.length > 1) return _lichessUser(seg[1], maxGames);
      if (seg.isNotEmpty && RegExp(r'^[A-Za-z0-9]{8,12}$').hasMatch(seg.first)) {
        return _lichessGame(seg.first.substring(0, 8));
      }
      throw ImportException('Link do Lichess não reconhecido. Use um estudo, uma partida ou um perfil.');
    }
    throw ImportException('Só links do Chess.com e do Lichess são suportados.');
  }

  Uri? _asUri(String text) {
    if (!text.contains('.') && !text.contains('/')) return null;
    final withScheme = text.startsWith('http') ? text : 'https://$text';
    final uri = Uri.tryParse(withScheme);
    if (uri == null || uri.host.isEmpty) return null;
    return uri;
  }

  Future<String> _get(Uri uri, {String? accept}) async {
    late http.Response res;
    try {
      res = await _client.get(uri, headers: {
        'User-Agent': _ua,
        if (accept != null) 'Accept': accept,
      }).timeout(const Duration(seconds: 40));
    } catch (e) {
      throw ImportException('Sem conexão com ${uri.host}. Verifique a internet e tente de novo.');
    }
    if (res.statusCode == 404) throw ImportException('Não encontrado (404). Confira o link ou o usuário.');
    if (res.statusCode == 403 || res.statusCode == 401) {
      throw ImportException('Acesso negado por ${uri.host}. A coleção/estudo precisa estar público ou compartilhado por link.');
    }
    if (res.statusCode == 429) throw ImportException('${uri.host} pediu para esperar um pouco (muitas requisições).');
    if (res.statusCode != 200) throw ImportException('Erro ${res.statusCode} ao acessar ${uri.host}.');
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  // ------------------------------------------------------------ Chess.com

  Future<OnlineGames> _chesscomCollection(Uri uri) async {
    String? id = _uuid.firstMatch(uri.path)?.group(0);
    if (id == null) {
      final html = await _get(uri);
      id = extractChesscomCollectionId(html);
      if (id == null) {
        throw ImportException('Não encontrei a coleção nessa página. Ela está compartilhada por link?');
      }
    }
    final pgns = <String>[];
    String title = 'Coleção do Chess.com';
    var page = 1;
    var totalPages = 1;
    do {
      final body = await _get(Uri.https('www.chess.com', '/callback/library/collections/$id/items', {
        'page': '$page',
        'itemsPerPage': '100',
        'gameSort': '1',
      }), accept: 'application/json');
      final json = jsonDecode(body) as Map<String, dynamic>;
      final details = json['details'];
      if (details is Map && details['name'] is String) title = details['name'] as String;
      final meta = json['meta'];
      if (meta is Map) totalPages = int.tryParse('${meta['totalPages']}') ?? 1;
      for (final item in (json['data'] as List? ?? const [])) {
        final pgn = chesscomItemPgn(item);
        if (pgn != null) pgns.add(pgn);
      }
      page++;
    } while (page <= totalPages && page <= 50);
    if (pgns.isEmpty) throw ImportException('A coleção "$title" não tem partidas que eu consiga ler.');
    // A coleção lista da mais nova para a mais antiga: importa na ordem original.
    return OnlineGames(title: title, pgn: pgns.reversed.join('\n\n'), count: pgns.length);
  }

  Future<OnlineGames> _chesscomUser(String user, int maxGames) async {
    final u = user.toLowerCase();
    final body = await _get(Uri.https('api.chess.com', '/pub/player/$u/games/archives'), accept: 'application/json');
    final archives = ((jsonDecode(body) as Map)['archives'] as List? ?? const []).cast<String>();
    if (archives.isEmpty) throw ImportException('O usuário $user não tem partidas no Chess.com.');
    final games = <String>[];
    for (final url in archives.reversed) {
      final pgn = await _get(Uri.parse('$url/pgn'));
      final split = splitPgnGames(pgn);
      games.insertAll(0, split);
      if (games.length >= maxGames) break;
    }
    final last = games.length > maxGames ? games.sublist(games.length - maxGames) : games;
    return OnlineGames(title: tr('Chess.com · $user'), pgn: last.join('\n\n'), count: last.length, myNames: [user]);
  }

  // -------------------------------------------------------------- Lichess

  Future<OnlineGames> _lichessStudy(String studyId, String? chapterId) async {
    final path = chapterId == null ? '/api/study/$studyId.pgn' : '/api/study/$studyId/$chapterId.pgn';
    final pgn = await _get(Uri.https('lichess.org', path, {'comments': 'true', 'variations': 'true'}),
        accept: 'application/x-chess-pgn');
    final games = splitPgnGames(pgn);
    if (games.isEmpty) throw ImportException('Esse estudo está vazio ou é privado.');
    final name = RegExp(r'\[StudyName "([^"]*)"\]').firstMatch(pgn)?.group(1) ?? 'Estudo do Lichess';
    return OnlineGames(title: name, pgn: games.join('\n\n'), count: games.length);
  }

  Future<OnlineGames> _lichessGame(String gameId) async {
    final pgn = await _get(Uri.https('lichess.org', '/game/export/$gameId', {'clocks': 'false', 'evals': 'false'}),
        accept: 'application/x-chess-pgn');
    return OnlineGames(title: tr('Lichess'), pgn: pgn, count: 1);
  }

  Future<OnlineGames> _lichessUser(String user, int maxGames) async {
    final pgn = await _get(
        Uri.https('lichess.org', '/api/games/user/$user', {
          'max': '$maxGames',
          'clocks': 'false',
          'evals': 'false',
          'opening': 'true',
        }),
        accept: 'application/x-chess-pgn');
    final games = splitPgnGames(pgn);
    if (games.isEmpty) throw ImportException('O usuário $user não tem partidas no Lichess.');
    // A API devolve da mais nova para a mais antiga.
    return OnlineGames(title: tr('Lichess · $user'), pgn: games.reversed.join('\n\n'), count: games.length, myNames: [user]);
  }
}

/// Encontra o id (UUID) da coleção no HTML da página do Chess.com.
String? extractChesscomCollectionId(String html) {
  final decoded = html.replaceAllMapped(
    RegExp(r'\\u([0-9A-Fa-f]{4})'),
    (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)),
  );
  final m = RegExp(r'libraryCollection[^{]*\{"id":"([0-9a-f-]{36})"').firstMatch(decoded);
  return m?.group(1);
}

/// PGN de um item de coleção do Chess.com (JSON).
String? chesscomItemPgn(Object? item) {
  if (item is! Map) return null;
  final data = item['typeSpecificData'];
  String? pgn;
  if (data is Map && data['pgn'] is String) pgn = data['pgn'] as String;
  pgn ??= (data is Map && data['shareData'] is Map) ? (data['shareData'] as Map)['pgn'] as String? : null;
  if (pgn == null || pgn.trim().isEmpty) return null;
  // id do item na coleção: reimportar a coleção não duplica
  final id = item['id'];
  return id is String && id.isNotEmpty ? '[BookcaseSourceId "chesscom-lib:$id"]\n${pgn.trim()}' : pgn.trim();
}

/// Separa um texto com várias partidas PGN.
List<String> splitPgnGames(String text) {
  final norm = text.replaceAll('\r\n', '\n').trim();
  if (norm.isEmpty) return const [];
  return norm
      .split(RegExp(r'\n\s*\n(?=\[)'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}
