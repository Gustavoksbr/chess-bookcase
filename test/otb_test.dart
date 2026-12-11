import 'package:chess_bookcase/chess/game_link.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/prep/otb.dart';
import 'package:chess_bookcase/prep/otb_search.dart';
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
}
