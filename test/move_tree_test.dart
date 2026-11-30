import 'package:chess_bookcase/chess/move_tree.dart';
import 'package:chess_bookcase/chess/pgn_io.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

const samplePgn = '''
[Event "Aberto de Florianópolis"]
[Site "Florianópolis"]
[Date "2020.11.14"]
[Round "4"]
[White "Você"]
[Black "Carlos M."]
[Result "1-0"]
[WhiteElo "1850"]
[BlackElo "1920"]
[TimeControl "5400+30"]
[Termination "Normal"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 (5... Nxe4 6. d4 b5 { Variante Aberta }) 6. Re1 b5 7. Bb3 d6 8. c3 O-O 9. h3 Na5 \$5 1-0
''';

void main() {
  test('importa PGN com variante, comentário e NAG', () {
    final tree = MoveTree.fromPgn(samplePgn);
    final main = tree.mainline;
    expect(main.length, 18);
    expect(main.last.san, 'Na5');
    expect(main.last.nags, [5]);
    final be7 = main[9];
    expect(be7.san, 'Be7');
    expect(be7.parent!.children.length, 2);
    final alt = be7.parent!.children[1];
    expect(alt.san, 'Nxe4');
    expect(alt.mainChild!.mainChild!.comments.single.trim(), 'Variante Aberta');
  });

  test('ida e volta PGN preserva a árvore', () {
    final tree = MoveTree.fromPgn(samplePgn);
    final text = tree.toMovetext();
    final again = MoveTree.fromPgn(text);
    expect(again.toMovetext(), text);
    expect(again.mainline.length, 18);
  });

  test('jogar, excluir e promover variante', () {
    final tree = MoveTree.fromFen(null);
    final e4 = tree.play(tree.root, NormalMove.fromUci('e2e4'));
    final d4 = tree.play(tree.root, NormalMove.fromUci('d2d4'), draft: true);
    expect(tree.root.children, [e4, d4]);
    expect(identical(tree.play(tree.root, NormalMove.fromUci('e2e4')), e4), isTrue);
    expect(tree.hasDraft, isTrue);
    tree.promoteToMainline(d4);
    expect(tree.root.children.first, d4);
    expect(tree.nodeAt(d4.path), d4);
    tree.clearDraft();
    expect(tree.hasDraft, isFalse);
    tree.delete(d4);
    expect(tree.root.children, [e4]);
  });

  test('numeração dos lances', () {
    final tree = MoveTree.fromPgn('1. e4 e5 2. Nf3');
    final m = tree.mainline;
    expect(m[0].isWhiteMove, isTrue);
    expect(m[0].moveNumber, 1);
    expect(m[1].isWhiteMove, isFalse);
    expect(m[1].moveNumber, 1);
    expect(m[2].moveNumber, 2);
  });

  test('cabeçalhos viram campos e voltam para o PGN', () {
    final games = parseManyPgn('$samplePgn\n\n$samplePgn');
    expect(games.length, 2);
    final rec = recordFromPgn(games.first, folderId: null);
    expect(rec.white, 'Você');
    expect(rec.whiteElo, '1850');
    expect(rec.round, '4');
    expect(rec.timeInitial, '90');
    expect(rec.timeIncrement, '30');
    expect(rec.speed, 'Clássico');
    expect(rec.result, '1-0');
    expect(rec.plyCount, 18);
    rec.mySide = 'white';
    expect(rec.myScore, 1);
    final pgn = exportPgn(rec, folderPath: 'Floripa/Rodadas');
    expect(pgn, contains('[TimeControl "5400+30"]'));
    expect(pgn, contains('[BookcaseFolder "Floripa/Rodadas"]'));
    final back = recordFromPgn(PgnGame.parsePgn(pgn));
    expect(back.mySide, 'white');
    expect(back.movetext, rec.movetext);
  });

  test('posição inicial personalizada (FEN)', () {
    const fen = '8/8/8/4k3/8/8/4K3/4R3 w - - 0 1';
    final g = GameRecord(startFen: fen);
    final tree = MoveTree.fromFen(fen);
    final n = tree.play(tree.root, NormalMove.fromUci('e1e4'));
    g.movetext = tree.toMovetext();
    final again = MoveTree.fromPgn(g.movetext, fen: g.startFen);
    expect(again.mainline.single.san, n.san);
    expect(exportPgn(g), contains('[FEN "$fen"]'));
  });

  test('datas', () {
    expect(displayDate('2020.11.14'), '14/11/2020');
    expect(displayDate('2020.??.??'), '2020');
    expect(pgnDateFrom(DateTime(2020, 1, 5)), '2020.01.05');
  });
}
