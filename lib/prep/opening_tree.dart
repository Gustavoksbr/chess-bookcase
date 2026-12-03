import 'dart:isolate';

import 'package:dartchess/dartchess.dart';

import '../chess/move_tree.dart';
import '../db/models.dart';

/// Estatística de um lance numa posição (como no OpeningTree).
class TreeMove {
  TreeMove(this.san);
  final String san;
  int count = 0;
  int white = 0;
  int draws = 0;
  int black = 0;
  String lastDate = '';
  final List<int> gameIds = [];
}

/// Árvore de aberturas montada a partir de um conjunto de partidas:
/// para cada posição, os lances jogados e seus resultados.
class OpeningTree {
  OpeningTree._();

  final Map<String, Map<String, TreeMove>> _byPos = {};
  final Map<String, List<int>> _gamesAt = {};
  int games = 0;

  static String key(Position pos) => pos.fen.split(' ').take(4).join(' ');

  /// Monta a árvore. [maxPly]: até que lance olhar (abertura e meio-jogo).
  /// O trabalho pesado roda em outro isolate, para a tela não travar.
  static Future<OpeningTree> build(List<GameRecord> list, {int maxPly = 50}) {
    final lite = _lite(list);
    if (lite.length < 30) return Future.value(_buildSync(lite, maxPly));
    return Isolate.run(() => _buildSync(lite, maxPly));
  }

  /// Monta a árvore e já devolve como PGN com variantes (tudo fora da tela principal).
  static Future<String> buildMovetext(List<GameRecord> list, {int maxPly = 50}) {
    final lite = _lite(list);
    return Isolate.run(() => _buildSync(lite, maxPly).toMoveTree().toMovetext());
  }

  static List<GameRecord> _lite(List<GameRecord> list) => [
        for (final g in list)
          GameRecord(id: g.id, movetext: g.movetext, startFen: g.startFen, result: g.result, date: g.date)
      ];

  static OpeningTree _buildSync(List<GameRecord> list, int maxPly) {
    final t = OpeningTree._();
    for (final g in list) {
      MoveTree tree;
      try {
        tree = MoveTree.fromPgn(g.movetext, fen: g.startFen);
      } catch (_) {
        continue;
      }
      t.games++;
      var pos = tree.root.position;
      var ply = 0;
      for (final node in tree.mainline) {
        if (ply++ >= maxPly) break;
        final k = key(pos);
        (t._gamesAt[k] ??= []).add(g.id!);
        final m = (t._byPos[k] ??= {})[node.san] ??= TreeMove(node.san);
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
        if (m.gameIds.length < 200) m.gameIds.add(g.id!);
        pos = node.position;
      }
      (t._gamesAt[key(pos)] ??= []).add(g.id!);
    }
    return t;
  }

  /// Lances jogados nesta posição, do mais para o menos frequente.
  List<TreeMove> movesAt(Position pos) {
    final l = (_byPos[key(pos)]?.values.toList() ?? <TreeMove>[])..sort((a, b) => b.count.compareTo(a.count));
    return l;
  }

  /// Partidas que passaram por esta posição.
  List<int> gamesAt(Position pos) => _gamesAt[key(pos)] ?? const [];

  /// Junta tudo numa partida com variantes (linha principal = lance mais jogado),
  /// com a contagem em comentários. Serve para abrir no tabuleiro e copiar o PGN.
  MoveTree toMoveTree({int maxPly = 24, int maxNodes = 3000}) {
    final out = MoveTree.fromFen(null);
    out.gameComments = ['Árvore de $games partidas'];
    var nodes = 0;
    void walk(MoveNode at, int ply) {
      if (ply >= maxPly || nodes >= maxNodes) return;
      for (final m in movesAt(at.position)) {
        final move = at.position.parseSan(m.san);
        if (move == null) continue;
        final child = out.play(at, move);
        child.comments = ['${m.count}× · +${m.white} =${m.draws} −${m.black}'];
        nodes++;
        walk(child, ply + 1);
        if (nodes >= maxNodes) return;
      }
    }

    walk(out.root, 0);
    return out;
  }
}
