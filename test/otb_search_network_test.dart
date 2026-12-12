@Tags(['network'])
library;

import 'package:chess_bookcase/online_import.dart' show splitPgnGames;
import 'package:chess_bookcase/prep/otb.dart';
import 'package:chess_bookcase/prep/otb_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

// Busca presencial de verdade, com um jogador de elite: tem que achar partidas.
const hikaru = 2016192;
const nome = 'Nakamura, Hikaru';

int dele(String pgn) => splitPgnGames(pgn).where((g) => otbSide(g, hikaru, nome).isNotEmpty).length;

// ignore: avoid_print
void log(String s) => print(s);

void main() {
  test('Lichess: transmissões do Hikaru e partidas dele', () async {
    final c = http.Client();
    final li = Lichess(c);
    final List<LiTour> tours;
    final String method;
    try {
      (tours, method) = await li.tours(hikaru, 'Nakamura_Hikaru', ['Nakamura', 'Hikaru Nakamura'], maxPages: 2);
    } on Exception catch (e) {
      // o IP da CI é compartilhado: o Lichess às vezes limita (429); no celular isso não acontece assim
      if ('$e'.contains('muitas requisições')) {
        markTestSkipped('Lichess limitou o IP da CI: $e');
        return;
      }
      rethrow;
    }
    log('LICHESS ($method): ${tours.length} torneios: ${tours.take(5).map((t) => t.name).join(' | ')}');
    expect(tours, isNotEmpty);
    var games = 0, checked = 0;
    for (final t in tours.where((t) => !t.online && !onlineRe.hasMatch('${t.tourSlug} ${t.name}')).take(8)) {
      final pgns = await li.tourGames(t, hikaru, maxGames: 4);
      checked++;
      if (pgns == null) {
        log('LICHESS: ${t.name}: não jogou');
        continue;
      }
      final n = dele(pgns.join('\n\n'));
      log('LICHESS: ${t.name}: $n partidas dele');
      games += n;
      if (games >= 6) break;
    }
    log('LICHESS: $games partidas em $checked torneios conferidos');
    expect(games, greaterThan(0));
    c.close();
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('chess-results: torneios do Hikaru, banco de partidas e fichas', () async {
    final c = http.Client();
    final cr = ChessResults(c);
    final rows = await cr.playerSearch(fideId: hikaru);
    log('CHESS-RESULTS: ${rows.length} torneios: ${rows.take(5).map((r) => '${r.name} (${r.date}) tnr${r.tnr}').join(' | ')}');
    expect(rows, isNotEmpty);
    final bulk = await cr.searchGames(fideId: hikaru);
    final nb = dele(bulk);
    log('CHESS-RESULTS: banco de partidas pelo ID FIDE: ${splitPgnGames(bulk).length} partidas, $nb dele');
    var fromCards = 0;
    final real = rows.where((r) => junkReason(r.name, r.date) == null).toList()..sort((a, b) => b.date.compareTo(a.date));
    for (final r in real.take(6)) {
      final card = await cr.playerCard(r.tnr, snr: r.snr, name: 'Hikaru Nakamura');
      final links = card.rounds.where((x) => x.pgnId != null).toList();
      log('CHESS-RESULTS: ${card.tournament.isEmpty ? r.name : card.tournament}: ${card.rounds.length} rodadas, ${links.length} com partida');
      for (final x in links.take(2)) {
        final p = await cr.gamePage(x.pgnId!);
        final pgn = buildPgnFromPage(card.tournament, r.date, r.tnr, x, p, nome);
        if (p.moves.isNotEmpty && dele(pgn) > 0) fromCards++;
      }
    }
    log('CHESS-RESULTS: $fromCards partidas pelas fichas (amostra)');
    expect(nb + fromCards, greaterThan(0));
    c.close();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
