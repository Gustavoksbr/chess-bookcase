import 'package:chess_bookcase/chess/move_tree.dart';
import 'package:chess_bookcase/chess/pgn_io.dart';
import 'package:chess_bookcase/online_import.dart';
import 'package:dartchess/dartchess.dart';
import 'package:chess_bookcase/prep/opponents.dart';
import 'package:flutter_test/flutter_test.dart';

// Partida no formato exportado pela biblioteca do Chess.com (nomes fictícios).
const chesscomPgn = r'''[Event "?"]
[Site "Cidade Teste"]
[Date "2026.01.01"]
[Round "4"]
[White "Ana Souza"]
[Black "Pedro Alves"]
[Result "*"]
[WhiteElo "1700"]
[BlackElo "1900"]
[TimeControl "90 + 30"]

1. e4 c5 2. Nf3 d6 3. d4 cxd4 4. Nxd4 Nf6 5. Nc3 a6 6. Bc4 e6 7. Bb3 Be7 (7...
b5 8. g4?! {[%c_effect g4;square;g4;type;Inaccuracy;persistent;true]} (8. O-O
Be7) 8... b4 9. g5 bxc3 10. gxf6 Qxf6) (7... b6?! {[%c_effect
b6;square;b6;type;Inaccuracy;persistent;true]}) 8. g4 h6 (8... O-O 9. g5) 9. Be3
Nc6? {[%c_effect c6;square;c6;type;Mistake;persistent;true]} (9... b5 10. a3)
(9... Qc7 10. f4) 10. Nxc6 bxc6 11. f4? {[%c_effect
f4;square;f4;type;Mistake;persistent;true]} 11... d5! {[%c_effect
d5;square;d5;type;GreatFind;persistent;true]} 12. Rg1 dxe4?! {[%c_effect
e4;square;e4;type;Inaccuracy;persistent;true]} (12... c5?? {[%c_effect
c5;square;c5;type;Blunder;persistent;true]}) 13. Qe2 Bb4? 14. Bd2 Nd5 (14... Bxc3
15. Bxc3) 15. O-O-O e3?! 16. Be1 ☒ (16. Bxe3 Bxc3 17.
bxc3 Qa5 18. Bd4) (16. Be1 Rb8?! {[%c_effect
b8;square;b8;type;Inaccuracy;persistent;true] +0.48}) 16... Be7?! (16... O-O ☒) 17. Nxd5 *''';

void main() {
  test('PGN do Chess.com com marcas e símbolos estranhos', () {
    final games = parseManyPgn(chesscomPgn);
    expect(games.length, 1);
    final rec = recordFromPgn(games.first, myNames: ['ana souza']);
    expect(rec.mySide, 'white');
    expect(rec.timeInitial, '90');
    expect(rec.timeIncrement, '30');
    expect(rec.speed, 'Clássico');
    final tree = MoveTree.fromPgn(rec.movetext);
    expect(tree.mainline.length, 33); // até 17. Nxd5
    expect(tree.mainline.last.san, 'Nxd5');
    // variantes preservadas
    final be7 = tree.mainline[13];
    expect(be7.san, 'Be7');
    expect(be7.parent!.children.length, 3);
  });

  test('id da coleção no HTML da página', () {
    const html = r"""libraryLocked: true,
      libraryCollection: JSON.parse('{"id":"00000000-1111-2222-3333-444444444444","slug":"teste\u00')""";
    expect(extractChesscomCollectionId(html), '00000000-1111-2222-3333-444444444444');
  });

  test('separa várias partidas', () {
    final g = splitPgnGames('[White "a"]\n\n1. e4 *\n\n[White "b"]\n\n1. d4 *\n');
    expect(g.length, 2);
  });

  test('item de coleção', () {
    expect(chesscomItemPgn({'typeSpecificData': {'pgn': '1. e4 *'}}), '1. e4 *');
    expect(chesscomItemPgn({'typeSpecificData': {}}), isNull);
  });

  test('importa estudo e usuário do Lichess', () async {
    final importer = OnlineImporter();
    final user = await importer.fetch('DrNykterstein', userSource: OnlineSource.lichess, maxGames: 5);
    expect(user.count, 5);
    final game = await importer.fetch('https://lichess.org/${_firstGameId(user.pgn)}');
    expect(game.count, 1);
    importer.close();
  }, tags: 'network');

  test('importa usuário do Chess.com', () async {
    final importer = OnlineImporter();
    final r = await importer.fetch('hikaru', userSource: OnlineSource.chesscom, maxGames: 5);
    importer.close();
    expect(r.count, greaterThan(0));
    expect(PgnGame.parseMultiGamePgn(r.pgn), isNotEmpty);
  }, tags: 'network');

  test('confere contas nos dois sites', () async {
    expect(await verifyAccount('lichess', 'DrNykterstein'), contains('DrNykterstein'));
    expect(await verifyAccount('chesscom', 'hikaru'), contains('Hikaru'));
    expect(() => verifyAccount('lichess', 'zz-conta-que-nao-existe-123'), throwsA(isA<AccountError>()));
  }, tags: 'network');
}

String _firstGameId(String pgn) =>
    RegExp(r'\[(?:Site "https://lichess\.org/|GameId ")([A-Za-z0-9]{8})').firstMatch(pgn)?.group(1) ??
    (throw StateError('sem id de partida no PGN:\n${pgn.substring(0, pgn.length < 600 ? pgn.length : 600)}'));
