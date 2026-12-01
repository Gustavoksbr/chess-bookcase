import 'dart:convert';

import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../online_import.dart';

const kChesscom = 'Chess.com';
const kLichess = 'Lichess';
const kWhite = 'Brancas';
const kBlack = 'Pretas';

class OpponentAccounts {
  OpponentAccounts({this.chesscom = '', this.lichess = ''});
  String chesscom;
  String lichess;

  factory OpponentAccounts.of(Folder f) {
    try {
      final m = jsonDecode(f.meta) as Map<String, dynamic>;
      return OpponentAccounts(chesscom: '${m['chesscom'] ?? ''}', lichess: '${m['lichess'] ?? ''}');
    } catch (_) {
      return OpponentAccounts();
    }
  }

  String toJson() => jsonEncode({'chesscom': chesscom, 'lichess': lichess});
}

/// Cria a pasta especial do oponente com as subpastas por site e cor.
Future<Folder> createOpponent(int? parentId, String name, OpponentAccounts acc) async {
  final db = LibraryDb.instance;
  final f = Folder(parentId: parentId, name: name, kind: 'opponent', meta: acc.toJson(), color: 5);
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

class UpdateResult {
  int added = 0;
  int skipped = 0;
  final errors = <String>[];
}

/// Baixa as últimas [maxGames] partidas de cada conta e guarda só as novas,
/// separadas em Site › Brancas/Pretas pela cor que o oponente jogou.
Future<UpdateResult> updateOpponent(Folder f,
    {int maxGames = 200, void Function(String)? onProgress}) async {
  final db = LibraryDb.instance;
  final acc = OpponentAccounts.of(f);
  final result = UpdateResult();
  final existing = (await db.gamesDeep(f.id!)).map(gameKey).toSet();
  final importer = OnlineImporter();
  try {
    for (final (site, user, source) in [
      (kChesscom, acc.chesscom, OnlineSource.chesscom),
      (kLichess, acc.lichess, OnlineSource.lichess),
    ]) {
      if (user.isEmpty) continue;
      onProgress?.call('Baixando partidas de $user no $site…');
      OnlineGames online;
      try {
        online = await importer.fetch(user, userSource: source, maxGames: maxGames);
      } on ImportException catch (e) {
        result.errors.add('$site: ${e.message}');
        continue;
      }
      final siteFolder = await db.ensureFolder(f.id, site);
      final whiteFolder = await db.ensureFolder(siteFolder, kWhite);
      final blackFolder = await db.ensureFolder(siteFolder, kBlack);
      onProgress?.call('Organizando as partidas do $site…');
      for (final pg in parseManyPgn(online.pgn)) {
        final white = (pg.headers['White'] ?? '').toLowerCase() == user.toLowerCase();
        final black = (pg.headers['Black'] ?? '').toLowerCase() == user.toLowerCase();
        if (!white && !black) continue;
        final rec = recordFromPgn(pg, folderId: white ? whiteFolder : blackFolder);
        final k = gameKey(rec);
        if (existing.contains(k)) {
          result.skipped++;
          continue;
        }
        existing.add(k);
        await db.insertGame(rec);
        result.added++;
      }
    }
  } finally {
    importer.close();
  }
  return result;
}

/// Cor que o oponente (ou você) jogou numa partida, pela pasta em que ela está.
String colorOfGame(GameRecord g, Map<int, Folder> folders) {
  final name = folders[g.folderId]?.name;
  if (name == kWhite) return 'white';
  if (name == kBlack) return 'black';
  return g.mySide;
}
