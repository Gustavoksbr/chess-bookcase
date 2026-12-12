@Tags(['network'])
library;

import 'package:chess_bookcase/db/library_db.dart';
import 'package:chess_bookcase/prep/opponents.dart';
import 'package:chess_bookcase/prep/otb.dart';
import 'package:chess_bookcase/prep/prep_filter.dart';
import 'package:chess_bookcase/prep/views.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/test_db.dart';

// Prep de verdade, como um usuário faria: oponente Hikaru Nakamura com a conta do
// Chess.com (rápidas do último mês) e o jogador FIDE (partidas presenciais).

// ignore: avoid_print
void log(String s) => print(s);

String pgnDate(DateTime d) =>
    '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';

void main() {
  setUpAll(setUpTestDb);

  test('prep real: Hikaru (Chess.com + presencial)', () async {
    final db = LibraryDb.instance;
    final opp = await createOpponent(null, 'Hikaru Nakamura');
    final month = DateTime.now().subtract(const Duration(days: 31));
    final cc = await addSource(opp, 'chesscom', 'hikaru', PrepFilter(speeds: {'Rápido'}, from: pgnDate(month)));
    final otb = await addOtbSource(opp, FidePlayer(id: 2016192, name: 'Nakamura, Hikaru'), PrepFilter());

    final dl = PrepDownloads.instance;
    final started = DateTime.now();
    dl.start(opp);
    var lastMsg = '';
    // a busca presencial completa leva bem mais; pausa depois de alguns minutos
    while (dl.isRunning(opp.id!) || dl.stateOf(opp.id!) == null) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final m = dl.stateOf(opp.id!)?.message ?? '';
      if (m != lastMsg) {
        log('  ${DateTime.now().difference(started).inSeconds}s · $m');
        lastMsg = m;
      }
      if (DateTime.now().difference(started) > const Duration(minutes: 6) && !(dl.stateOf(opp.id!)?.pauseRequested ?? true)) {
        log('  pausando…');
        dl.pause(opp.id!);
      }
      if (DateTime.now().difference(started) > const Duration(minutes: 9)) break;
    }
    final st = dl.stateOf(opp.id!)!;
    log('ESTADO: added=${st.added} skipped=${st.skipped} unidentified=${st.unidentified} paused=${st.paused} errors=${st.errors}');

    final ccGames = await db.gamesDeep(cc.id!);
    final otbGames = await db.gamesDeep(otb.id!);
    final otbFolder = (await db.folder(otb.id!))!;
    final found = otbFound(otbFolder);
    log('CHESS.COM: ${ccGames.length} partidas rápidas do último mês');
    log('PRESENCIAL: ${otbGames.length} partidas · ${found.length} torneios achados '
        '(${found.where((t) => t.source == 'lichess').length} Lichess, ${found.where((t) => t.source == 'chess-results').length} chess-results) '
        '· erros: ${folderMeta(otbFolder)['auto_errors']}');
    for (final g in otbGames.take(5)) {
      log('  ${g.white} × ${g.black} · ${g.event} · ${g.date} · ${g.result}');
    }

    final folders = {for (final f in await db.allFolders()) f.id!: f};
    final tree = await treeGames((await db.folder(opp.id!))!, folders);
    final white = tree.where((g) => colorOfGame(g, folders) == 'white').length;
    log('ÁRVORE: ${tree.length} partidas ($white de brancas, ${tree.length - white} de pretas)');

    expect(otbGames, isNotEmpty, reason: 'nenhuma partida presencial do Hikaru');
    expect(tree.length, ccGames.length + otbGames.length);
    expect(tree.every((g) => colorOfGame(g, folders).isNotEmpty), isTrue, reason: 'partida sem a cor dele');
  }, timeout: const Timeout(Duration(minutes: 12)));
}
