import 'package:chess_bookcase/chess/move_tree.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/prep/opening_tree.dart';
import 'package:chess_bookcase/prep/opponents.dart';
import 'package:chess_bookcase/prep/position_index.dart';
import 'package:chess_bookcase/prep/prep_filter.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

GameRecord g(int id, String moves, String result) => GameRecord(id: id, movetext: moves, result: result);

void main() {
  test('estatísticas por posição e árvore em PGN', () async {
    final tree = await OpeningTree.build([
      g(1, '1. e4 e5 2. Nf3 *', '1-0'),
      g(2, '1. e4 c5 *', '0-1'),
      g(3, '1. e4 e5 2. Bc4 *', '1/2-1/2'),
      g(4, '1. d4 d5 *', '1-0'),
    ]);
    expect(tree.games, 4);
    final first = tree.movesAt(Chess.initial);
    expect(first.first.san, 'e4');
    expect(first.first.count, 3);
    expect(first.first.white, 1);
    expect(first.first.black, 1);
    expect(first.first.draws, 1);
    final afterE4 = Chess.initial.play(Chess.initial.parseSan('e4')!);
    expect(tree.movesAt(afterE4).map((m) => m.san), ['e5', 'c5']);
    expect(tree.gamesAt(afterE4).toSet(), {1, 2, 3});

    final merged = tree.toMoveTree();
    final pgn = merged.toMovetext();
    final again = MoveTree.fromPgn(pgn);
    expect(again.root.children.map((n) => n.san), ['e4', 'd4']);
    expect(again.mainline.take(2).map((n) => n.san), ['e4', 'e5']);
    expect(again.root.children.first.comments.single, contains('3×'));
  });

  test('limite de lances corta os raros, não um ramo inteiro', () async {
    final tree = await OpeningTree.build([
      for (final (i, r) in ['e5', 'c5', 'e6', 'c6', 'd6', 'g6'].indexed) g(i + 1, '1. e4 $r *', '*'),
      for (var i = 0; i < 4; i++) g(100 + i, '1. d4 d5 2. c4 *', '*'),
    ]);
    final t = tree.toMoveTree(maxNodes: 3);
    expect(t.root.children.map((n) => n.san), ['e4', 'd4']);
    expect(t.root.children.last.children.single.san, 'd5');
    expect(t.gameComments.join(' '), contains('omitidos'));
    // sem limite apertado, entra tudo
    final all = tree.toMoveTree();
    expect(all.root.children.first.children.length, 6);
    expect(all.gameComments.join(' '), isNot(contains('omitidos')));
  });

  test('chave de partida para não duplicar', () {
    final a = GameRecord(site: 'https://lichess.org/abcd1234');
    expect(gameKey(a), 'lichess:abcd1234');
    final b = GameRecord(extraHeaders: 'Link\thttps://www.chess.com/game/live/1');
    expect(gameKey(b), 'chesscom:1');
  });

  test('cor do jogador estudado vem da partida, não da pasta', () {
    final g = GameRecord(folderId: 7, extraHeaders: 'Rated\ttrue');
    setSubject(g, 'black');
    expect(colorOfGame(g, {}), 'black');
    setSubject(g, 'white');
    expect(colorOfGame(g, {}), 'white');
    expect(g.extraHeaders.split('\n').where((l) => l.startsWith(kSubjectHeader)).length, 1);
    expect(g.extraHeaders.contains('Rated\ttrue'), isTrue);
    // formato antigo: pela pasta Brancas/Pretas
    final old = GameRecord(folderId: 3);
    expect(colorOfGame(old, {3: Folder(id: 3, name: kBlack)}), 'black');
  });

  test('fonte guarda site, usuário e filtro', () {
    final f = Folder(name: 'x', kind: 'source');
    setFolderMeta(f, {'site': 'lichess', 'user': 'Fulano'});
    setSourceFilter(f, PrepFilter(color: 'white'));
    final info = SourceInfo.of(f)!;
    expect(info.folderName, 'Lichess (Fulano)');
    expect(sourceFilter(f).color, 'white');
    expect(sourceFilterChanged(f), isFalse);
    setFolderMeta(f, folderMeta(f)..['downloaded'] = siteSignature(PrepFilter()));
    expect(sourceFilterChanged(f), isTrue);
  });

  test('índice de posições: lances, fim da partida e transposições', () {
    final rows = positionRowsOf('1. e4 e5 *', '');
    expect(rows.map((r) => r.$3), ['e4', 'e5', '']);
    expect(rows.map((r) => r.$1), [0, 1, 2]);
    final a = positionRowsOf('1. e4 e6 2. d4 *', '').last.$2;
    final b = positionRowsOf('1. d4 e6 2. e4 *', '').last.$2;
    expect(a, b);
    expect(positionRowsOf('1. e4 *', '').first.$2, isNot(a));
    // para no limite do índice
    final long = List.generate(40, (i) => '${i + 1}. ${i.isEven ? 'Nf3 Nf6' : 'Ng1 Ng8'}').join(' ');
    expect(positionRowsOf('$long *', '').length, kIndexPlies);
  });
}
