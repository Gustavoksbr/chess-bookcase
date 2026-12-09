import 'package:chess_bookcase/prep/otb.dart';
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
}
