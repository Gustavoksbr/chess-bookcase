import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../chess/move_tree.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import 'opening_tree.dart';

/// Até que meio-lance cada partida entra no índice (25 lances de cada lado).
const kIndexPlies = 50;

/// Número da posição no índice (tabuleiro, vez, roques e en passant; sem contadores).
int positionHash(String key) {
  // FNV-1a de 64 bits
  var h = 0xcbf29ce484222325;
  for (final c in key.codeUnits) {
    h ^= c;
    h = h * 0x100000001b3; // estoura em 64 bits de propósito
  }
  return h;
}

/// Linhas do índice de uma partida: (meio-lance, posição, lance jogado nela).
/// No fim vai a posição final com lance '' (a partida terminou ali).
List<(int, int, String)> positionRowsOf(String movetext, String startFen) {
  final tree = MoveTree.fromPgn(movetext, fen: startFen.isEmpty ? null : startFen);
  final out = <(int, int, String)>[];
  var pos = tree.root.position;
  var ply = 0;
  for (final node in tree.mainline) {
    if (ply >= kIndexPlies) return out;
    out.add((ply, positionHash(OpeningTree.key(pos)), node.san));
    pos = node.position;
    ply++;
  }
  out.add((ply, positionHash(OpeningTree.key(pos)), ''));
  return out;
}

Map<int, List<(int, int, String)>> _rowsFor(List<(int, String, String)> games) {
  final out = <int, List<(int, int, String)>>{};
  for (final (id, movetext, fen) in games) {
    try {
      out[id] = positionRowsOf(movetext, fen);
    } catch (_) {
      out[id] = const []; // PGN ilegível: marca como feita para não tentar sempre
    }
  }
  return out;
}

Future<Map<int, List<(int, int, String)>>> _rowsInIsolate(List<(int, String, String)> games) =>
    Isolate.run(() => _rowsFor(games));

/// Mantém o índice de posições em dia, em segundo plano e fora da tela principal.
class PositionIndexer extends ChangeNotifier {
  PositionIndexer._();
  static final PositionIndexer instance = PositionIndexer._();

  bool _running = false;
  Completer<void>? _idle;
  int pending = 0;

  /// Indexa as partidas que ainda não têm índice (todas, aos poucos).
  Future<void> catchUp() async {
    if (_running) return _idle?.future;
    _running = true;
    _idle = Completer<void>();
    try {
      final db = LibraryDb.instance;
      while (true) {
        final ids = await db.unindexedGames(limit: 300);
        if (ids.isEmpty) break;
        pending = ids.length;
        notifyListeners();
        final sw = Stopwatch()..start();
        await _index(await db.gamesByIds(ids));
        if (kDebugMode) debugPrint('[árvore] índice: ${ids.length} partidas em ${sw.elapsedMilliseconds} ms');
      }
    } catch (e) {
      debugPrint('índice de posições: $e');
    } finally {
      pending = 0;
      _running = false;
      _idle?.complete();
      notifyListeners();
    }
  }

  /// Garante o índice destas partidas agora (primeira vez que a árvore abre).
  /// [onProgress] recebe quantas faltam.
  Future<void> ensure(Iterable<int> ids, {void Function(int done, int total)? onProgress}) async {
    // se o índice já está sendo feito aqui, espera em vez de fazer o mesmo trabalho duas vezes
    if (_running) await _idle?.future;
    final db = LibraryDb.instance;
    final missing = await db.unindexedGames(ids: ids);
    for (var i = 0; i < missing.length; i += 300) {
      onProgress?.call(i, missing.length);
      final part = missing.sublist(i, i + 300 > missing.length ? missing.length : i + 300);
      await _index(await db.gamesByIds(part));
    }
    onProgress?.call(missing.length, missing.length);
  }

  Future<void> _index(List<GameRecord> games) async {
    if (games.isEmpty) return;
    final rows = await _rowsInIsolate([for (final g in games) (g.id!, g.movetext, g.startFen)]);
    await LibraryDb.instance.savePositions(rows);
  }
}

/// Árvore de uma pasta lida do índice: cada posição é uma consulta rápida ao banco.
class IndexedTree {
  IndexedTree(List<GameRecord> games) : _games = {for (final g in games) g.id!: g};

  final Map<int, GameRecord> _games;
  final Map<int, (List<TreeMove>, List<int>)> _cache = {};
  final Map<int, Future<(List<TreeMove>, List<int>)>> _pending = {};

  int get games => _games.length;
  Iterable<GameRecord> get gameList => _games.values;

  /// Já carregado (sem esperar)?
  (List<TreeMove>, List<int>)? peek(String key) => _cache[positionHash(key)];

  /// Lances desta posição (do mais jogado ao menos) e as partidas que passaram por ela.
  Future<(List<TreeMove>, List<int>)> at(String key) async {
    final h = positionHash(key);
    final hit = _cache[h];
    if (hit != null) return hit;
    return _pending[h] ??= _load(h).whenComplete(() => _pending.remove(h));
  }

  /// Esquece uma busca que está demorando demais (a próxima chamada a [at] tenta de novo).
  void forgetPending(String key) => _pending.remove(positionHash(key));

  Future<(List<TreeMove>, List<int>)> _load(int h) async {
    final moves = <String, TreeMove>{};
    final ids = <int>{};
    // nunca espera para sempre: se o banco travar, dá erro e a tela tenta de novo
    final rows = await LibraryDb.instance.positionRows(h).timeout(const Duration(seconds: 10));
    for (final (id, san) in rows) {
      final g = _games[id];
      if (g == null) continue;
      ids.add(id);
      if (san.isEmpty) continue;
      final m = moves[san] ??= TreeMove(san);
      m.count++;
      switch (g.result) {
        case '1-0':
          m.white++;
        case '0-1':
          m.black++;
        case '1/2-1/2':
          m.draws++;
      }
      if (g.date.compareTo(m.lastDate) > 0) m.lastDate = g.date;
      if (m.gameIds.length < 200) m.gameIds.add(id);
    }
    final list = moves.values.toList()..sort((a, b) => b.count.compareTo(a.count));
    return _cache[h] = (list, ids.toList());
  }
}
