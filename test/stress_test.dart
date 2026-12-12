@Tags(['stress'])
library;

import 'dart:io';
import 'dart:math';

import 'package:chess_bookcase/db/library_db.dart';
import 'package:chess_bookcase/prep/opening_tree.dart';
import 'package:chess_bookcase/prep/opponents.dart';
import 'package:chess_bookcase/prep/position_index.dart';
import 'package:chess_bookcase/prep/prep_filter.dart';
import 'package:chess_bookcase/prep/views.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/test_db.dart';

// Estresse: um oponente com milhares de partidas chegando de uma vez (o caso em que o
// app fechou). Mede tempo e memória de cada etapa; não é essencial para a versão sair.

// ignore: avoid_print
void log(String s) => print(s);

const total = 6000;

String randomGame(Random r, int i) {
  Position pos = Chess.initial;
  final sans = <String>[];
  final plies = 30 + r.nextInt(60);
  for (var k = 0; k < plies && !pos.isGameOver; k++) {
    final moves = <NormalMove>[];
    for (final e in pos.legalMoves.entries) {
      for (final to in e.value.squares) {
        final promo = pos.board.roleAt(e.key) == Role.pawn && SquareSet.backranks.has(to);
        moves.add(NormalMove(from: e.key, to: to, promotion: promo ? Role.queen : null));
      }
    }
    // abertura mais concentrada (como na vida real), depois aleatório
    final m = moves[k < 6 ? r.nextInt(min(3, moves.length)) : r.nextInt(moves.length)];
    final (p2, san) = pos.makeSan(m);
    sans.add(san);
    pos = p2;
  }
  final buf = StringBuffer();
  for (var k = 0; k < sans.length; k++) {
    if (k.isEven) buf.write('${k ~/ 2 + 1}. ');
    buf.write('${sans[k]} ');
  }
  final res = ['1-0', '0-1', '1/2-1/2'][r.nextInt(3)];
  final white = i.isEven;
  final day = DateTime(2020).add(Duration(minutes: i * 37));
  String d(int n) => n.toString().padLeft(2, '0');
  final date = '${day.year}.${d(day.month)}.${d(day.day)}';
  return '[Event "Rated blitz game"]\n[Site "https://lichess.org/s${i.toString().padLeft(7, '0')}"]\n'
      '[Date "$date"]\n[UTCDate "$date"]\n[UTCTime "${d(day.hour)}:${d(day.minute)}:00"]\n'
      '[White "${white ? 'alvo' : 'op$i'}"]\n[Black "${white ? 'op$i' : 'alvo'}"]\n[Result "$res"]\n'
      '[WhiteElo "2100"]\n[BlackElo "2050"]\n[TimeControl "180+0"]\n\n$buf$res\n\n';
}

int rssMb() => ProcessInfo.currentRss ~/ (1024 * 1024);

void main() {
  setUpAll(setUpTestDb);

  test('$total partidas num oponente: baixar, indexar e montar a árvore', () async {
    final r = Random(7);
    final sw = Stopwatch()..start();
    final pgns = [for (var i = 0; i < total; i++) randomGame(r, i)];
    final body = pgns.join();
    log('gerou $total partidas (${body.length ~/ 1024} KB) em ${sw.elapsedMilliseconds} ms · RSS ${rssMb()} MB');

    final db = LibraryDb.instance;
    final opp = await createOpponent(null, 'Estresse');
    final src = await addSource(opp, 'lichess', 'alvo', PrepFilter());
    var peak = rssMb();
    sw.reset();
    await http.runWithClient(() async {
      PrepDownloads.instance.start(opp);
      while (PrepDownloads.instance.isRunning(opp.id!)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        peak = max(peak, rssMb());
      }
    }, () => MockClient((_) async => http.Response(body, 200)));
    final st = PrepDownloads.instance.stateOf(opp.id!)!;
    log('download+gravação: ${sw.elapsedMilliseconds} ms · novas ${st.added} · erros ${st.errors} · pico RSS $peak MB');
    expect(st.errors, isEmpty);
    expect(await db.gamesDeep(src.id!), hasLength(total));

    sw.reset();
    await PositionIndexer.instance.catchUp();
    log('índice de posições: ${sw.elapsedMilliseconds} ms · RSS ${rssMb()} MB');

    sw.reset();
    final folders = {for (final f in await db.allFolders()) f.id!: f};
    final games = await treeGames((await db.folder(opp.id!))!, folders);
    log('ler partidas da árvore: ${sw.elapsedMilliseconds} ms (${games.length})');
    sw.reset();
    final tree = await OpeningTree.build(games);
    log('montar a árvore: ${sw.elapsedMilliseconds} ms · ${tree.games} partidas · RSS ${rssMb()} MB');
    expect(tree.games, total);

    sw.reset();
    final again = await db.gamesDeep(src.id!);
    log('abrir a pasta (todas as partidas): ${sw.elapsedMilliseconds} ms · ${again.length}');
  }, timeout: const Timeout(Duration(minutes: 15)));
}
