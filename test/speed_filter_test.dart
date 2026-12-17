import 'package:chess_bookcase/chess/pgn_io.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/prep/prep_filter.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

// Ritmo das partidas presenciais e o filtro que sabe a fonte e o torneio.

GameRecord rec(String tags) => recordFromPgn(PgnGame.parsePgn('$tags\n\n1. e4 e5 *'));

void main() {
  test('ritmo pelo TimeControl, inclusive clássico de vários períodos', () {
    expect(rec('[TimeControl "5400+30"]').speed, 'Clássico');
    expect(rec('[TimeControl "40/5400+30:1800+30"]').speed, 'Clássico');
    expect(rec('[TimeControl "40/7200:3600"]').speed, 'Clássico');
    expect(rec('[TimeControl "900+10"]').speed, 'Rápido');
    expect(rec('[TimeControl "180+2"]').speed, 'Blitz');
    expect(rec('[TimeControl "1/259200"]').speed, 'Correspondência');
    expect(rec('[TimeControl "-"]').speed, 'Correspondência');
    expect(rec('[Event "Aberto"]').speed, '');
    // o chess-results não diz o ritmo; o app põe o do torneio
    expect(rec('[BookcaseSpeed "Rápido"]').speed, 'Rápido');
  });

  test('filtro: fonte, torneio e ritmo desconhecido', () {
    final otb = rec('[Event "Aberto de Natal"]');
    final otb2 = rec('[Event "Copa X"]\n[TimeControl "5400+30"]');
    final li = rec('[Event "Rated blitz game"]\n[TimeControl "180+2"]');

    final f = PrepFilter(sites: {'otb'});
    expect(f.matches(otb, '', site: 'otb'), isTrue);
    expect(f.matches(li, '', site: 'lichess'), isFalse);

    final t = PrepFilter(events: {'Copa X'});
    expect(t.matches(otb2, '', site: 'otb'), isTrue);
    expect(t.matches(otb, '', site: 'otb'), isFalse);
    expect(t.matches(li, '', site: 'lichess'), isTrue, reason: 'torneio só vale para as FIDE');

    final c = PrepFilter(speeds: {'Clássico'});
    expect(c.matches(otb, '', site: 'otb'), isFalse, reason: 'sem ritmo não é clássico');
    expect(c.matches(otb, '', site: 'otb', lenientSpeed: true), isTrue, reason: 'no download, guarda');
    expect(PrepFilter(speeds: {unknownSpeed}).matches(otb, '', site: 'otb'), isTrue);

    final j = PrepFilter.fromJson(PrepFilter(sites: {'otb'}, events: {'Copa X'}).toJson());
    expect(j.sites, {'otb'});
    expect(j.events, {'Copa X'});
    expect(j.isEmpty, isFalse);
    expect(PrepFilter().toJson().containsKey('sites'), isFalse, reason: 'assinatura dos filtros antigos não muda');
  });
}
