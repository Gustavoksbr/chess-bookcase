import 'dart:async';
import 'dart:convert';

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
Future<Folder> createOpponent(int? parentId, String name, OpponentAccounts acc, PrepFilter filter) async {
  final db = LibraryDb.instance;
  final f = Folder(parentId: parentId, name: name, kind: 'opponent', color: 5);
  acc.saveTo(f);
  setFolderFilter(f, filter);
  await db.insertFolder(f);
  for (final site in [if (acc.chesscom.isNotEmpty) kChesscom, if (acc.lichess.isNotEmpty) kLichess]) {
    final s = await db.ensureFolder(f.id, site);
    await db.ensureFolder(s, kWhite);
    await db.ensureFolder(s, kBlack);
  }
  return f;
}

/// Chave para não importar a mesma partida duas vezes.
String gameKey(GameRecord g) {
  for (final line in g.extraHeaders.split('\n')) {
    if (line.startsWith('Link\t')) return line.substring(5).trim();
    if (line.startsWith('GameId\t')) return 'lichess:${line.substring(7).trim()}';
  }
  if (g.site.startsWith('http')) return g.site.trim();
  return '${g.white}|${g.black}|${g.date}|${g.round}|${g.plyCount}';
}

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
    final filter = folderFilter(f);
    final existing = {for (final g in await db.gamesDeep(f.id!)) gameKey(g): g};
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

    Future<void> save(PgnGame<PgnNodeData> pg, String user, int whiteFolder, int blackFolder, String site) async {
      final white = (pg.headers['White'] ?? '').toLowerCase() == user.toLowerCase();
      final black = (pg.headers['Black'] ?? '').toLowerCase() == user.toLowerCase();
      if (!white && !black) return;
      final rec = recordFromPgn(pg, folderId: white ? whiteFolder : blackFolder);
      // a cor não limita o download (o filtro de cor é só para a árvore)
      if (!(filter.copy()..color = '').matches(rec, white ? 'white' : 'black')) return;
      final k = gameKey(rec);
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
          await _chesscom(client, acc.chesscom, filter, (pg) => save(pg, acc.chesscom, w, b, kChesscom), tick);
        } catch (e) {
          st.errors.add('Chess.com: ${_msg(e)}');
        }
      }
      if (acc.lichess.isNotEmpty) {
        try {
          final site = await db.ensureFolder(f.id, kLichess);
          final w = await db.ensureFolder(site, kWhite), b = await db.ensureFolder(site, kBlack);
          await _lichess(client, acc.lichess, filter, (pg) => save(pg, acc.lichess, w, b, kLichess), tick);
        } catch (e) {
          st.errors.add('Lichess: ${_msg(e)}');
        }
      }
      // lembra com que filtro a pasta foi baixada
      final fresh = await db.folder(f.id!);
      if (fresh != null && st.errors.isEmpty) {
        final m = folderMeta(fresh);
        m['downloaded'] = filter.downloadSignature;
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

  Future<String> _get(http.Client c, Uri uri) async {
    final res = await c.get(uri, headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 60));
    if (res.statusCode == 404) throw Exception('usuário não encontrado');
    if (res.statusCode == 429) throw Exception('muitas requisições, tente daqui a pouco');
    if (res.statusCode != 200) throw Exception('erro ${res.statusCode}');
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  /// Chess.com: arquivo mês a mês (o JSON informa se valeu rating).
  Future<void> _chesscom(http.Client c, String user, PrepFilter filter,
      Future<void> Function(PgnGame<PgnNodeData>) save, void Function(String) tick) async {
    final u = user.toLowerCase();
    final list = jsonDecode(await _get(c, Uri.https('api.chess.com', '/pub/player/$u/games/archives')));
    final archives = ((list as Map)['archives'] as List? ?? const []).cast<String>();
    String month(String url) {
      final p = Uri.parse(url).pathSegments;
      return '${p[p.length - 2]}.${p.last}';
    }

    final fromM = filter.from.length >= 7 ? filter.from.substring(0, 7) : '';
    final toM = filter.to.length >= 7 ? filter.to.substring(0, 7) : '';
    final wanted = archives.where((a) {
      final m = month(a);
      return (fromM.isEmpty || m.compareTo(fromM) >= 0) && (toM.isEmpty || m.compareTo(toM) <= 0);
    }).toList();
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
    }
  }

  /// Lichess: recebe as partidas aos poucos (stream), já filtradas pelo servidor.
  Future<void> _lichess(http.Client c, String user, PrepFilter filter,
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

    final params = <String, String>{
      'clocks': 'false',
      'evals': 'false',
      'opening': 'true',
      if (filter.speeds.isNotEmpty) 'perfType': filter.speeds.map((s) => perf[s]).whereType<String>().join(','),
      if (ms(filter.from) != null) 'since': '${ms(filter.from)}',
      if (ms(filter.to, end: true) != null) 'until': '${ms(filter.to, end: true)}',
      if (filter.rated == 'yes') 'rated': 'true',
      if (filter.rated == 'no') 'rated': 'false',
    };
    tick('Lichess: conectando…');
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
          await save(pg);
        }
      }
    }
    for (final text in splitPgnGames(buffer)) {
      for (final pg in parseManyPgn(text)) {
        await save(pg);
      }
    }
  }
}
