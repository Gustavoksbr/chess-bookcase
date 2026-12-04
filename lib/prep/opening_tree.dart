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

  /// Partidas cujo PGN não deu para ler (ficam fora da árvore).
  int failed = 0;

  static String key(Position pos) => pos.fen.split(' ').take(4).join(' ');

  /// Monta a árvore. [maxPly]: até que lance olhar (abertura e meio-jogo).
  /// O trabalho pesado roda em outro isolate, para a tela não travar.
  static Future<OpeningTree> build(List<GameRecord> list, {int maxPly = 50}) {
    final lite = _lite(list);
    if (lite.length < 30) return Future.value(_buildSync(lite, maxPly));
    return Isolate.run(() => _buildSync(lite, maxPly));
  }

  /// Monta a árvore e já devolve como PGN com variantes (tudo fora da tela principal).
  static Future<String> buildMovetext(List<GameRecord> list, {int maxPly = 50, int maxNodes = 4000}) {
    final lite = _lite(list);
    return Isolate.run(() => _buildSync(lite, maxPly).toMoveTree(maxNodes: maxNodes).toMovetext());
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
        t.failed++;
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
  ///
  /// Os lances entram do mais jogado para o menos jogado no conjunto inteiro
  /// (não ramo por ramo): se passar de [maxNodes], ficam de fora só os lances
  /// mais raros, nunca um ramo inteiro como 1.d4.
  MoveTree toMoveTree({int maxPly = 30, int maxNodes = 4000}) {
    final out = MoveTree.fromFen(null);
    final heap = _Heap();
    var seq = 0;
    void push(MoveNode at, int ply) {
      if (ply >= maxPly) return;
      for (final m in movesAt(at.position)) {
        heap.add(_Cand(at, m, ply, seq++));
      }
    }

    push(out.root, 0);
    var nodes = 0;
    var omitted = 0;
    while (heap.isNotEmpty) {
      final c = heap.removeFirst();
      if (nodes >= maxNodes) {
        omitted++;
        continue;
      }
      final move = c.at.position.parseSan(c.m.san);
      if (move == null) continue;
      final child = out.play(c.at, move);
      child.comments = ['${c.m.count}× · +${c.m.white} =${c.m.draws} −${c.m.black}'];
      nodes++;
      push(child, c.ply + 1);
    }
    out.gameComments = [
      'Árvore de $games partidas',
      if (failed > 0) '$failed partida(s) com PGN ilegível ficaram de fora',
      if (omitted > 0) 'Mostrando os $nodes lances mais jogados; $omitted lance(s) raros omitidos '
          '(a aba Árvore do explorador mostra tudo)',
    ];
    return out;
  }
}

class _Cand {
  _Cand(this.at, this.m, this.ply, this.seq);
  final MoveNode at;
  final TreeMove m;
  final int ply;
  final int seq;

  /// Mais jogado primeiro; no empate, mais raso; depois na ordem em que apareceu.
  bool before(_Cand o) =>
      m.count != o.m.count ? m.count > o.m.count : ply != o.ply ? ply < o.ply : seq < o.seq;
}

/// Fila de prioridade simples (heap binário).
class _Heap {
  final _a = <_Cand>[];
  bool get isNotEmpty => _a.isNotEmpty;

  void add(_Cand c) {
    _a.add(c);
    var i = _a.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (!_a[i].before(_a[p])) break;
      final t = _a[i];
      _a[i] = _a[p];
      _a[p] = t;
      i = p;
    }
  }

  _Cand removeFirst() {
    final top = _a.first;
    final last = _a.removeLast();
    if (_a.isNotEmpty) {
      _a[0] = last;
      var i = 0;
      while (true) {
        final l = 2 * i + 1, r = l + 1;
        var m = i;
        if (l < _a.length && _a[l].before(_a[m])) m = l;
        if (r < _a.length && _a[r].before(_a[m])) m = r;
        if (m == i) break;
        final t = _a[i];
        _a[i] = _a[m];
        _a[m] = t;
        i = m;
      }
    }
    return top;
  }
}
