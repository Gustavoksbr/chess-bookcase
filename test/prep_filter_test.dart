import 'package:chess_bookcase/chess/pgn_io.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/prep/prep_filter.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('filtro por ritmo, período, rating e adversário', () {
    final g = GameRecord(speed: 'Blitz', date: '2026.05.10', whiteElo: '1800', blackElo: '1650', event: 'Rated Blitz game');
    expect(PrepFilter().matches(g, 'white'), isTrue);
    expect(PrepFilter(speeds: {'Rápido'}).matches(g, 'white'), isFalse);
    expect(PrepFilter(speeds: {'Blitz', 'Rápido'}).matches(g, 'white'), isTrue);
    expect(PrepFilter(from: '2026.06.01').matches(g, 'white'), isFalse);
    expect(PrepFilter(to: '2026.06.01').matches(g, 'white'), isTrue);
    expect(PrepFilter(rated: 'yes').matches(g, 'white'), isTrue);
    expect(PrepFilter(rated: 'no').matches(g, 'white'), isFalse);
    // adversário de quem jogou de brancas é o das pretas (1650)
    expect(PrepFilter(minOppElo: 1600, maxOppElo: 1700).matches(g, 'white'), isTrue);
    expect(PrepFilter(minOppElo: 1700).matches(g, 'white'), isFalse);
    expect(PrepFilter(color: 'black').matches(g, 'white'), isFalse);
  });

  test('rating do Chess.com pelo cabeçalho Rated', () {
    expect(isRated(GameRecord(extraHeaders: 'Rated\tfalse')), isFalse);
    expect(isRated(GameRecord(event: 'Live Chess')), isNull);
  });

  test('filtro salvo na pasta', () {
    final f = Folder(name: 'x', meta: '{"chesscom":"abc"}');
    setFolderFilter(f, PrepFilter(speeds: {'Blitz'}, rated: 'yes'));
    expect(folderFilter(f).speeds, {'Blitz'});
    expect(folderMeta(f)['chesscom'], 'abc');
    expect(folderFilter(f).summary(), contains('Blitz'));
  });

  test('ritmo do Chess.com sem incremento e partidas diárias', () {
    GameRecord rec(String tc) => recordFromPgn(PgnGame.parsePgn('[TimeControl "$tc"]\n\n1. e4 *'));
    expect(rec('180').speed, 'Blitz');
    expect(rec('60').speed, 'Bullet');
    expect(rec('1/86400').speed, 'Correspondência');
  });
}
