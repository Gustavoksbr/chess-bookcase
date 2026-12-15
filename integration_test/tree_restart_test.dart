// Reproduz o relato do vídeo (árvore lenta/parada depois de baixar e de reabrir o app),
// com uma prep de verdade: Chess.com "gustavoksbr", últimos 3 meses.
//
// Roda em duas fases, com o app FECHADO de verdade entre elas (adb force-stop no CI):
//   fase 1 (app sem dados): baixa a prep, abre a árvore de brancas, troca para pretas;
//   fase 2 (a prep já existe): abre o app de novo, vai ao Tabuleiro, mede a árvore; troca de cor.
// Mede quanto tempo a árvore leva para mostrar os lances e se ela só aparece depois de
// trocar de aba (o bug relatado).
import 'package:chess_bookcase/chess/openings.dart';
import 'package:chess_bookcase/db/library_db.dart';
import 'package:chess_bookcase/i18n.dart';
import 'package:chess_bookcase/main.dart';
import 'package:chess_bookcase/prep/opponents.dart';
import 'package:chess_bookcase/prep/prep_filter.dart';
import 'package:chess_bookcase/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// ignore: avoid_print
void log(String s) => print('[teste] $s');


Future<void> settle(WidgetTester t, [double seconds = 1]) async {
  for (var i = 0; i < (seconds * 10).ceil(); i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('árvore depois de baixar e de reabrir', (tester) async {
    final problems = <String>[];
    // fase 2 = o app já tem a prep (a fase 1 baixou e o CI fechou o app de verdade)
    final phase = (await LibraryDb.instance.allFolders()).any((f) => f.name == 'Gustavo') ? 2 : 1;
    log('FASE $phase');
    await AppSettings.instance.load();
    await Openings.instance.load();
    AppSettings.instance.lang = 'pt';
    AppSettings.instance.welcomed = true;
    AppSettings.instance.engineOnOpen = false;
    setLang('pt');
    await binding.convertFlutterSurfaceToImage();

    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 300));
      await binding.takeScreenshot('arvore_f${phase}_$name');
    }

    Future<void> tap(Finder f, String what, {double wait = 1}) async {
      final h = f.hitTestable();
      if (h.evaluate().isEmpty) {
        log('NÃO ENCONTRADO: $what');
        problems.add('não encontrado: $what');
        return;
      }
      await tester.tap(h.first);
      await settle(tester, wait);
    }

    /// Lances visíveis na árvore = cabeçalho "Lance" sem a barrinha de "carregando".
    bool treeShown() =>
        find.text('Lance').hitTestable().evaluate().isNotEmpty &&
        find.byType(LinearProgressIndicator).hitTestable().evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).hitTestable().evaluate().isEmpty;

    /// Mede até a árvore aparecer sozinha (até [seconds]); se não aparecer, testa se
    /// trocar de aba "destrava" (o bug relatado) e registra.
    Future<void> measure(String what, {double seconds = 20}) async {
      final sw = Stopwatch()..start();
      while (sw.elapsedMilliseconds < seconds * 1000) {
        if (treeShown()) {
          log('TEMPO $what: ${sw.elapsedMilliseconds} ms');
          await shot(what.replaceAll(' ', '_'));
          return;
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      await shot('${what.replaceAll(' ', '_')}_parada');
      await tap(find.text('Biblioteca'), 'aba Biblioteca', wait: 0.5);
      await tap(find.text('Tabuleiro'), 'aba Tabuleiro', wait: 0.5);
      final after = treeShown();
      log('PARADA $what: nada em ${seconds}s; depois de trocar de aba: ${after ? 'APARECEU (bug)' : 'continua carregando'}');
      problems.add('$what: árvore não apareceu em ${seconds}s${after ? ' (só depois de trocar de aba)' : ''}');
    }

    if (phase == 1) {
      final db = LibraryDb.instance;
      final opp = await createOpponent(null, 'Gustavo');
      final from = DateTime.now().subtract(const Duration(days: 92));
      String two(int n) => n.toString().padLeft(2, '0');
      await addSource(opp, 'chesscom', 'gustavoksbr', PrepFilter(from: '${from.year}.${two(from.month)}.${two(from.day)}'));
      await tester.pumpWidget(const ChessBookcaseApp());
      await settle(tester, 2);
      final sw = Stopwatch()..start();
      PrepDownloads.instance.start(opp);
      while (PrepDownloads.instance.isRunning(opp.id!) && sw.elapsed < const Duration(minutes: 4)) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      final n = (await db.gamesDeep(opp.id!)).length;
      log('DOWNLOAD: $n partidas em ${sw.elapsed.inSeconds} s; erros: ${PrepDownloads.instance.stateOf(opp.id!)?.errors}');

      // como no vídeo: logo depois do download, abrir a árvore
      await tap(find.text('Biblioteca'), 'aba Biblioteca');
      await tap(find.text('Gustavo'), 'oponente Gustavo', wait: 2);
      await tap(find.text('Abrir árvore'), 'Abrir árvore');
      await tap(find.text('Brancas').last, 'árvore de brancas', wait: 0.1);
      await measure('brancas logo depois do download', seconds: 40);
      await tap(find.text('e4'), 'lance e4', wait: 0.1);
      await measure('brancas depois de 1.e4', seconds: 10);
      await tap(find.byTooltip('Início'), 'início', wait: 0.3);
      await tap(find.text('Pr'), 'filtro Pretas', wait: 0.1);
      await measure('pretas', seconds: 20);
    } else {
      // o app acabou de ser aberto de novo (o CI fechou o processo antes)
      await tester.pumpWidget(const ChessBookcaseApp());
      await settle(tester, 2);
      await tap(find.text('Tabuleiro'), 'aba Tabuleiro', wait: 0.1);
      if (find.text('Árvore').hitTestable().evaluate().isEmpty) {
        // o tabuleiro da árvore não voltou aberto (o processo foi morto): abre de novo
        log('tabuleiro reaberto sem a árvore; abrindo pela pasta');
        await tap(find.text('Biblioteca'), 'aba Biblioteca');
        await tap(find.text('Gustavo'), 'oponente Gustavo', wait: 2);
        await tap(find.text('Abrir árvore'), 'Abrir árvore');
        await tap(find.text('Pretas').last, 'árvore de pretas', wait: 0.1);
      }
      await measure('pretas ao reabrir', seconds: 20);
      await tap(find.text('Br'), 'filtro Brancas', wait: 0.1);
      await measure('brancas ao reabrir', seconds: 20);
      await tap(find.text('Pr'), 'filtro Pretas', wait: 0.1);
      await measure('pretas de novo', seconds: 20);
    }
    log('PROBLEMAS (fase $phase): ${problems.isEmpty ? 'nenhum' : problems.join(' | ')}');
    expect(problems, isEmpty, reason: problems.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 12)));
}
