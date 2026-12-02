import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../online_import.dart' show splitPgnGames;
import 'prep_filter.dart';

const kChesscom = 'Chess.com';
const kLichess = 'Lichess';
const kWhite = 'Brancas';
const kBlack = 'Pretas';

class OpponentAccounts {
  OpponentAccounts({this.chesscom = '', this.lichess = ''});
  String chesscom;
  String lichess;

  factory OpponentAccounts.of(Folder f) {
    final m = folderMeta(f);
    return OpponentAccounts(chesscom: '${m['chesscom'] ?? ''}', lichess: '${m['lichess'] ?? ''}');
  }

  void saveTo(Folder f) {
    final m = folderMeta(f);
    m['chesscom'] = chesscom;
    m['lichess'] = lichess;
    setFolderMeta(f, m);
  }
}

/// Cria a pasta especial do oponente com as subpastas por site e cor.
Future<Folder> createOpponent(int? parentId, String name, OpponentAccounts acc,
    {required PrepFilter chesscom, required PrepFilter lichess}) async {
  final db = LibraryDb.instance;
  final f = Folder(parentId: parentId, name: name, kind: 'opponent', color: 5);
  acc.saveTo(f);
  setSiteFilter(f, 'chesscom', chesscom);
  setSiteFilter(f, 'lichess', lichess);
  await db.insertFolder(f);
  for (final site in [if (acc.chesscom.isNotEmpty) kChesscom, if (acc.lichess.isNotEmpty) kLichess]) {
    final s = await db.ensureFolder(f.id, site);
    await db.ensureFolder(s, kWhite);
    await db.ensureFolder(s, kBlack);
  }
  return f;
}

/// Assinatura do filtro de download de um site (inclui a cor).
String siteSignature(PrepFilter f) => jsonEncode(f.toJson());

/// O filtro de algum site mudou desde o último download completo?
bool siteFiltersChanged(Folder f) {
  final m = folderMeta(f);
  for (final site in ['chesscom', 'lichess']) {
    final d = m['downloaded_$site'];
    if (d is String && d != siteSignature(siteFilter(f, site))) return true;
  }
  return false;
}

/// Chave para não importar a mesma partida duas vezes.
String gameKey(GameRecord g) => (g..ensureIds()).sourceId;

/// Cor que o oponente (ou você) jogou numa partida, pela pasta em que ela está.
String colorOfGame(GameRecord g, Map<int, Folder> folders) {
  final name = folders[g.folderId]?.name;
  if (name == kWhite) return 'white';
  if (name == kBlack) return 'black';
  return g.mySide;
}

// ------------------------------------------------------------- downloads

/// Estado do download de um oponente (mostrado na pasta enquanto acontece).
class DownloadState {
  bool running = true;
  int added = 0;
  int skipped = 0;
  String message = 'Começando…';
  final errors = <String>[];
}

/// Downloads em segundo plano: o app continua livre enquanto as partidas chegam.
class PrepDownloads extends ChangeNotifier {
  PrepDownloads._();
  static final PrepDownloads instance = PrepDownloads._();

  static const _ua = 'ChessBookcase (Android app; github.com/Gustavoksbr/chess-bookcase)';
  final Map<int, DownloadState> _states = {};

  DownloadState? stateOf(int folderId) => _states[folderId];
  bool isRunning(int folderId) => _states[folderId]?.running ?? false;

  /// Baixa as partidas que passam no filtro da pasta (sem limite) e guarda só as novas.
  void start(Folder f) {
    if (isRunning(f.id!)) return;
    final st = DownloadState();
    _states[f.id!] = st;
    notifyListeners();
    _run(f, st).catchError((Object e) {
      st.errors.add(_msg(e));
      st.message = 'Parou com erro. Toque em Atualizar para continuar.';
    }).whenComplete(() {
      st.running = false;
      notifyListeners();
    });
  }

  Future<void> _run(Folder f, DownloadState st) async {
    final db = LibraryDb.instance;
    final acc = OpponentAccounts.of(f);
    final filters = {'chesscom': siteFilter(f, 'chesscom'), 'lichess': siteFilter(f, 'lichess')};
    final existing = {for (final g in await db.gamesDeep(f.id!)) (g..ensureIds()).sourceId: g};
    final client = http.Client();
    var lastNotify = DateTime.now();

    void tick(String msg) {
      st.message = msg;
      final now = DateTime.now();
      if (now.difference(lastNotify).inMilliseconds > 300) {
        lastNotify = now;
        notifyListeners();
      }
    }

    Future<void> save(PgnGame<PgnNodeData> pg, String user, int whiteFolder, int blackFolder, String site,
        PrepFilter filter) async {
      final white = (pg.headers['White'] ?? '').toLowerCase() == user.toLowerCase();
      final black = (pg.headers['Black'] ?? '').toLowerCase() == user.toLowerCase();
      if (!white && !black) return;
      final rec = recordFromPgn(pg, folderId: white ? whiteFolder : blackFolder);
      if (!filter.matches(rec, white ? 'white' : 'black')) return;
      final k = rec.sourceId;
      final old = existing[k];
      if (old != null) {
        // completa dados de partidas baixadas por versões antigas
        if ((old.speed.isEmpty && rec.speed.isNotEmpty) || (isRated(old) == null && isRated(rec) != null)) {
          old
            ..speed = rec.speed
            ..timeInitial = rec.timeInitial
            ..timeIncrement = rec.timeIncrement
            ..extraHeaders = rec.extraHeaders;
          await db.updateGame(old, touch: false);
        }
        st.skipped++;
        return;
      }
      existing[k] = rec;
      await db.insertGame(rec);
      st.added++;
      tick('$site: ${st.added} nova(s)…');
    }

    try {
      if (acc.chesscom.isNotEmpty) {
        try {
          final site = await db.ensureFolder(f.id, kChesscom);
          final w = await db.ensureFolder(site, kWhite), b = await db.ensureFolder(site, kBlack);
          await _chesscom(client, f.id!, acc.chesscom, filters['chesscom']!,
              (pg) => save(pg, acc.chesscom, w, b, kChesscom, filters['chesscom']!), tick);
        } catch (e) {
          st.errors.add('Chess.com: ${_msg(e)}');
        }
      }
      if (acc.lichess.isNotEmpty) {
        try {
          final site = await db.ensureFolder(f.id, kLichess);
          final w = await db.ensureFolder(site, kWhite), b = await db.ensureFolder(site, kBlack);
          await _lichess(client, f.id!, acc.lichess, filters['lichess']!,
              (pg) => save(pg, acc.lichess, w, b, kLichess, filters['lichess']!), tick);
        } catch (e) {
          st.errors.add('Lichess: ${_msg(e)}');
        }
      }
      // lembra com que filtro a pasta foi baixada
      final fresh = await db.folder(f.id!);
      if (fresh != null && st.errors.isEmpty) {
        final m = folderMeta(fresh);
        m['downloaded_chesscom'] = siteSignature(filters['chesscom']!);
        m['downloaded_lichess'] = siteSignature(filters['lichess']!);
        setFolderMeta(fresh, m);
        await db.updateFolder(fresh);
      }
      st.message = st.errors.isEmpty
          ? 'Concluído: ${st.added} nova(s)${st.skipped > 0 ? ', ${st.skipped} já salvas' : ''}'
          : 'Parou com erro (${st.added} salvas). Toque em Atualizar para continuar.';
    } finally {
      client.close();
    }
  }

  static String _msg(Object e) {
    final s = e.toString();
    if (s.contains('SocketException') || s.contains('ClientException') || s.contains('Timeout')) {
      return 'sem conexão';
    }
    return s.replaceFirst('Exception: ', '');
  }

  /// Marcadores de progresso (para retomar um download interrompido sem baixar tudo de novo).
  Future<Map<String, dynamic>> _cursor(int folderId, String site, PrepFilter filter) async {
    final f = await LibraryDb.instance.folder(folderId);
    final c = f == null ? null : folderMeta(f)['cursor_$site'];
    if (c is Map<String, dynamic> && c['sig'] == siteSignature(filter)) return c;
    return {'sig': siteSignature(filter)};
  }

  Future<void> _saveCursor(int folderId, String site, Map<String, dynamic> cursor) async {
    final db = LibraryDb.instance;
    final f = await db.folder(folderId);
    if (f == null) return;
    final m = folderMeta(f);
    m['cursor_$site'] = cursor;
    setFolderMeta(f, m);
    await db.updateFolder(f);
  }

  Future<String> _get(http.Client c, Uri uri) async {
    final res = await c.get(uri, headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 60));
    if (res.statusCode == 404) throw Exception('usuário não encontrado');
    if (res.statusCode == 429) throw Exception('muitas requisições, tente daqui a pouco');
    if (res.statusCode != 200) throw Exception('erro ${res.statusCode}');
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  /// Chess.com: arquivo mês a mês (o JSON informa se valeu rating).
  Future<void> _chesscom(http.Client c, int folderId, String user, PrepFilter filter,
      Future<void> Function(PgnGame<PgnNodeData>) save, void Function(String) tick) async {
    final u = user.toLowerCase();
    final cursor = await _cursor(folderId, 'chesscom', filter);
    final done = ((cursor['done'] as List?) ?? const []).map((e) => '$e').toSet();
    final list = jsonDecode(await _get(c, Uri.https('api.chess.com', '/pub/player/$u/games/archives')));
    final archives = ((list as Map)['archives'] as List? ?? const []).cast<String>();
    String month(String url) {
      final p = Uri.parse(url).pathSegments;
      return '${p[p.length - 2]}.${p.last}';
    }

    final fromM = filter.from.length >= 7 ? filter.from.substring(0, 7) : '';
    final toM = filter.to.length >= 7 ? filter.to.substring(0, 7) : '';
    final latest = archives.isEmpty ? '' : month(archives.last);
    final wanted = archives.where((a) {
      final m = month(a);
      // meses já baixados por completo são pulados (o mês atual sempre é revisto)
      if (done.contains(m) && m != latest) return false;
      return (fromM.isEmpty || m.compareTo(fromM) >= 0) && (toM.isEmpty || m.compareTo(toM) <= 0);
    }).toList();
    if (wanted.length < archives.length) tick('Chess.com: continuando (${wanted.length} mês(es) a baixar)…');
    var i = 0;
    for (final url in wanted.reversed) {
      i++;
      tick('Chess.com: mês ${month(url).replaceAll('.', '/')} ($i de ${wanted.length})…');
      final data = jsonDecode(await _get(c, Uri.parse(url))) as Map;
      for (final g in (data['games'] as List? ?? const [])) {
        if (g is! Map || g['rules'] != 'chess' || g['pgn'] is! String) continue;
        var pgn = g['pgn'] as String;
        if (g['rated'] is bool) pgn = '[Rated "${g['rated']}"]\n$pgn';
        for (final pg in parseManyPgn(pgn)) {
          await save(pg);
        }
      }
      done.add(month(url));
      cursor['done'] = done.toList()..sort();
      await _saveCursor(folderId, 'chesscom', cursor);
    }
  }

  /// Lichess: recebe as partidas aos poucos (stream, da mais nova para a mais antiga),
  /// já filtradas pelo servidor. Guarda até onde chegou para retomar depois.
  Future<void> _lichess(http.Client c, int folderId, String user, PrepFilter filter,
      Future<void> Function(PgnGame<PgnNodeData>) save, void Function(String) tick) async {
    const perf = {
      'Bullet': 'bullet,ultraBullet',
      'Blitz': 'blitz',
      'Rápido': 'rapid',
      'Clássico': 'classical',
      'Correspondência': 'correspondence',
    };
    int? ms(String pgnDate, {bool end = false}) {
      final d = parsePgnDate(pgnDate);
      if (d == null) return null;
      return (end ? d.add(const Duration(days: 1)) : d).millisecondsSinceEpoch;
    }

    int? gameTime(PgnGame<PgnNodeData> pg) {
      final d = RegExp(r'^(\d{4})\.(\d{2})\.(\d{2})$').firstMatch(pg.headers['UTCDate'] ?? '');
      final t = RegExp(r'^(\d{2}):(\d{2}):(\d{2})$').firstMatch(pg.headers['UTCTime'] ?? '');
      if (d == null) return null;
      return DateTime.utc(int.parse(d.group(1)!), int.parse(d.group(2)!), int.parse(d.group(3)!),
              t == null ? 0 : int.parse(t.group(1)!), t == null ? 0 : int.parse(t.group(2)!),
              t == null ? 0 : int.parse(t.group(3)!))
          .millisecondsSinceEpoch;
    }

    final base = <String, String>{
      'clocks': 'false',
      'evals': 'false',
      'opening': 'true',
      if (filter.speeds.isNotEmpty) 'perfType': filter.speeds.map((s) => perf[s]).whereType<String>().join(','),
      if (filter.rated == 'yes') 'rated': 'true',
      if (filter.rated == 'no') 'rated': 'false',
      if (filter.color.isNotEmpty) 'color': filter.color,
    };
    final since = ms(filter.from);
    final until = ms(filter.to, end: true);
    final cursor = await _cursor(folderId, 'lichess', filter);
    final newest = cursor['newest'] as int?;
    final oldest = cursor['oldest'] as int?;
    final complete = cursor['complete'] == true;

    // 1) partidas novas desde o último download (só confirma no fim)
    if (newest != null) {
      var top = newest;
      await _lichessStream(c, user, {
        ...base,
        'since': '${math.max(since ?? 0, newest + 1)}',
        if (until != null) 'until': '$until',
      }, (pg) async {
        final t = gameTime(pg);
        if (t != null && t > top) top = t;
        await save(pg);
      }, tick, 'novas');
      cursor['newest'] = top;
      await _saveCursor(folderId, 'lichess', cursor);
    }

    // 2) continua para trás de onde parou (ou baixa tudo, na primeira vez)
    if (!complete) {
      var count = 0;
      await _lichessStream(c, user, {
        ...base,
        if (since != null) 'since': '$since',
        if (oldest != null) 'until': '${oldest - 1}' else if (until != null) 'until': '$until',
      }, (pg) async {
        final t = gameTime(pg);
        if (t != null) {
          if (cursor['newest'] == null || t > (cursor['newest'] as int)) cursor['newest'] = t;
          if (cursor['oldest'] == null || t < (cursor['oldest'] as int)) cursor['oldest'] = t;
        }
        await save(pg);
        if (++count % 100 == 0) await _saveCursor(folderId, 'lichess', cursor);
      }, tick, oldest != null ? 'continuando' : 'histórico');
      cursor['complete'] = true;
      await _saveCursor(folderId, 'lichess', cursor);
    }
  }

  Future<void> _lichessStream(http.Client c, String user, Map<String, String> params,
      Future<void> Function(PgnGame<PgnNodeData>) onGame, void Function(String) tick, String label) async {
    tick('Lichess: conectando ($label)…');
    final req = http.Request('GET', Uri.https('lichess.org', '/api/games/user/$user', params))
      ..headers['User-Agent'] = _ua
      ..headers['Accept'] = 'application/x-chess-pgn';
    final res = await c.send(req).timeout(const Duration(seconds: 60));
    if (res.statusCode == 404) throw Exception('usuário não encontrado');
    if (res.statusCode == 429) throw Exception('muitas requisições, tente daqui a pouco');
    if (res.statusCode != 200) throw Exception('erro ${res.statusCode}');
    var buffer = '';
    final splitter = RegExp(r'\n\s*\n(?=\[Event )');
    await for (final chunk in res.stream.transform(const Utf8Decoder(allowMalformed: true))) {
      buffer += chunk.replaceAll('\r\n', '\n');
      final parts = buffer.split(splitter);
      buffer = parts.removeLast(); // a última pode estar incompleta
      for (final text in parts) {
        for (final pg in parseManyPgn(text)) {
          await onGame(pg);
        }
      }
    }
    for (final text in splitPgnGames(buffer)) {
      for (final pg in parseManyPgn(text)) {
        await onGame(pg);
      }
    }
  }
}
