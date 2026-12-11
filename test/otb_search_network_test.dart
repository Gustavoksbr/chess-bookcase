@Tags(['network'])
library;

import 'package:chess_bookcase/online_import.dart' show splitPgnGames;
import 'package:chess_bookcase/prep/otb.dart';
import 'package:chess_bookcase/prep/otb_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

// Busca presencial de verdade, com um jogador de elite: tem que achar partidas.
const hikaru = 2016192;

void main() {
  test('Lichess: torneios transmitidos do Hikaru e partidas dele', () async {
    final c = http.Client();
    final pc = PoliteClient(c);
    final tours = await lichessFideTours(pc, hikaru, maxPages: 1);
    // ignore: avoid_print
    print('LICHESS: ${tours.length} torneios: ${tours.take(5).map((t) => '${t.name} [${t.key}]').join(' | ')}');
    expect(tours, isNotEmpty);
    var games = 0;
    for (final t in tours.take(3)) {
      final pgn = await broadcastPgn(t.key.substring(3), c);
      final mine = splitPgnGames(pgn).where((g) => otbSide(g, hikaru, 'Nakamura, Hikaru').isNotEmpty).length;
      // ignore: avoid_print
      print('LICHESS: ${t.name}: ${splitPgnGames(pgn).length} partidas no torneio, $mine dele');
      games += mine;
    }
    expect(games, greaterThan(0));
    c.close();
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('chess-results: torneios do Hikaru e PGNs', () async {
    final c = http.Client();
    final pc = PoliteClient(c);
    final tours = await chessResultsTours(pc, hikaru);
    // ignore: avoid_print
    print('CHESS-RESULTS: ${tours.length} torneios: ${tours.take(5).map((t) => '${t.$1.name} -> ${t.$2}').join(' | ')}');
    expect(tours, isNotEmpty);
    var withPgn = 0, games = 0;
    for (final (t, card) in tours.take(8)) {
      final (title, pgns) = await chessResultsCard(pc, card, maxGames: 5);
      final mine = pgns.expand(splitPgnGames).where((g) => otbSide(g, hikaru, 'Nakamura, Hikaru').isNotEmpty).length;
      // ignore: avoid_print
      print('CHESS-RESULTS: ${title ?? t.name}: ${pgns.length} PGNs, $mine partidas dele');
      if (pgns.isNotEmpty) withPgn++;
      games += mine;
    }
    // ignore: avoid_print
    print('CHESS-RESULTS: $withPgn torneios com PGN, $games partidas dele (amostra de 8)');
    c.close();
  }, timeout: const Timeout(Duration(minutes: 8)));
}
