import 'package:chess_bookcase/chess/game_link.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/prep/otb.dart';
import 'package:chess_bookcase/prep/otb_search.dart';
import 'package:chess_bookcase/lichess_export.dart' show LichessAccount;
import 'dart:io';

import 'package:chess_bookcase/crash_log.dart';
import 'package:flutter_test/flutter_test.dart';

String pgn(Map<String, String> tags) =>
    '${tags.entries.map((e) => '[${e.key} "${e.value}"]').join('\n')}\n\n1. e4 e5 *\n';

void main() {
  test('nomes: ordem, acentos e abreviações', () {
    expect(sameName('Silva, Joao Pedro', 'Silva, João Pedro'), isTrue);
    expect(sameName('João Pedro Silva', 'Silva, Joao Pedro'), isTrue);
    expect(sameName('Silva, Maria', 'Silva, Joao Pedro'), isFalse);
    expect(sameName('Silva', 'Silva, Joao Pedro'), isFalse);
  });

  test('lado do jogador: ID FIDE primeiro, nome se não houver ID', () {
    expect(otbSide(pgn({'White': 'X', 'Black': 'Y', 'WhiteFideId': '123', 'BlackFideId': '456'}), 456, 'Z'), 'black');
    // IDs dos dois e nenhum é ele: não confia no nome
    expect(otbSide(pgn({'White': 'Silva, Joao', 'Black': 'Y', 'WhiteFideId': '1', 'BlackFideId': '2'}), 9, 'Silva, Joao'),
        '');
    expect(otbSide(pgn({'White': 'Silva, Joao', 'Black': 'Y'}), 9, 'Silva, Joao'), 'white');
    expect(otbSide(pgn({'White': 'A, B', 'Black': 'Silva, Joao', 'BlackFideId': '0'}), 9, 'Silva, Joao'), 'black');
  });

  test('PGN dentro de uma página', () {
    expect(extractPgn('<html><pre>[Event &quot;X&quot;]<br>[White "A"]\n\n1. e4 *</pre></html>'), startsWith('[Event "X"]'));
    expect(extractPgn('<html>sem partida</html>'), isNull);
  });

  test('link da partida no site de origem', () {
    final cc = GameRecord(site: 'Chess.com', extraHeaders: 'Link\thttps://www.chess.com/game/live/123');
    expect(gameLink(cc).toString(), 'https://www.chess.com/game/live/123');
    expect(gameLinkLabel(gameLink(cc)!), 'Ver no Chess.com');
    final li = GameRecord(site: 'https://lichess.org/abcd1234');
    expect(gameLinkLabel(gameLink(li)!), 'Ver no Lichess');
    expect(gameLink(GameRecord(site: 'Campo Mourão')), isNull);
  });

  test('chess-results: tabelas aninhadas e linhas da busca de jogador', () {
    const html = '<table><tr><th>No.</th><th>Name</th><th>ID</th><th>FideID</th><th>Tournament</th><th>End-Date</th></tr>'
        '<tr><td>1</td><td><a href="tnr111.aspx?lan=1&amp;art=9&amp;snr=4">Nakamura, Hikaru</a></td><td>2016192</td><td>2016192</td>'
        '<td><a href="tnr111.aspx?lan=1">Open X</a></td><td>2024/05/12</td></tr></table>';
    final rows = parsePlayerRows(html);
    expect(rows, hasLength(1));
    expect(rows.first.tnr, '111');
    expect(rows.first.snr, '4');
    expect(rows.first.name, 'Open X');
    expect(rows.first.date, '2024-05-12');
    final t = parseTables('<table><tr><td>a<table><tr><td>x</td></tr></table></td><td>b</td></tr></table>');
    expect(t.first.first.cells, ['a x', 'b']);
  });

  test('lances numa página, resultados e torneios de teste', () {
    final mv = findMoveRun('Nakamura (2780) - Carlsen (2830) 1.e4 e5 2.Nf3 Nc6 3.Bb5 1/2-1/2 outra coisa');
    expect(mv!.$1, '1. e4 e5 2. Nf3 Nc6 3. Bb5');
    expect(mv.$2, '1/2-1/2');
    expect(parseRes('½'), (0.5, false));
    expect(parseRes('+'), (1.0, true));
    expect(officialResult(1, 'black'), '0-1');
    expect(junkReason('Torneo de Prueba Arbitros', '2020-01-01'), isNotNull);
    expect(junkReason('Sharjah Masters', '2023-05-20'), isNull);
    expect(nameParts('Nakamura, Hikaru'), ('Nakamura', 'Hikaru', 'Hikaru Nakamura'));
    expect(decodeBytes([0x4d, 0xfc, 0x6c, 0x6c, 0x65, 0x72]), 'Müller');
  });

  test('a mesma partida em dois sites conta uma vez', () {
    const a = '[Event "X"]\n[White "Nakamura, Hikaru"]\n[Black "Carlsen, Magnus"]\n[Date "2024.05.01"]\n\n'
        '1. e4 { [%clk 1:30:00] } e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 d6 8. c3 O-O 1/2-1/2';
    const b = '[Event "Open X"]\n[White "GM Nakamura Hikaru"]\n[Black "Carlsen Magnus"]\n\n'
        '1.e4 e5 2.Nf3 Nc6 3.Bb5 a6 4.Ba4 Nf6 5.O-O Be7 6.Re1 b5 7.Bb3 d6 8.c3 O-O 1/2-1/2';
    expect(crossKey(a), crossKey(b));
    expect(isOddVariant('[Variant "Chess960"]\n\n1. e4 *'), isTrue);
    expect(isOnlineGame('[Site "Chess.com"]\n\n1. e4 *'), isTrue);
  });

  test('PKCE: desafio S256 (conferido com o hashlib do Python)', () {
    expect(LichessAccount.challengeFor('dBjftJeZ4CK-r5bCX5K-MoQ9Wk3eqkyrmwKvbCnw8mE'), 'daZxjeCSigRxIU9GpG90-RtIxr5RwDn6o0ok7zsIYg0');
  });

  test('erros amigáveis: sem conexão, mensagens do app e código para o resto', () {
    expect(friendlyError(const SocketException('Failed host lookup')), 'sem conexão');
    expect(friendlyError(Exception('Essa conta não existe no Lichess.')), 'Essa conta não existe no Lichess.');
    final msg = friendlyError(StateError('x'));
    expect(msg, startsWith('erro inesperado no app (código SE-'));
    expect(errorCode(StateError('x')), errorCode(StateError('y')));
  });
}
