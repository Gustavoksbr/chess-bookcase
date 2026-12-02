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

  test('identificador de origem e impressão digital', () {
    GameRecord rec(String headers) => recordFromPgn(PgnGame.parsePgn('$headers\n\n1. e4 e5 *'));
    expect(rec('[Site "https://lichess.org/AbCd1234"]').sourceId, 'lichess:AbCd1234');
    expect(rec('[Link "https://www.chess.com/game/live/987654"]').sourceId, 'chesscom:987654');
    expect(rec('[BookcaseSourceId "chesscom-lib:x-1"]').sourceId, 'chesscom-lib:x-1');
    final a = rec('[White "A"]\n[Black "B"]\n[Date "2026.12.03"]');
    final b = rec('[White "A"]\n[Black "B"]\n[Date "2026.12.03"]');
    expect(a.sourceId, startsWith('fp:'));
    expect(a.sourceId, b.sourceId);
    expect(a.uid, isNot(b.uid));
    final c = rec('[White "A"]\n[Black "C"]\n[Date "2026.12.03"]');
    expect(c.sourceId, isNot(a.sourceId));
    // exportar e reimportar mantém os identificadores
    final back = recordFromPgn(PgnGame.parsePgn(exportPgn(a)));
    expect(back.sourceId, a.sourceId);
    expect(back.uid, a.uid);
  });
}
