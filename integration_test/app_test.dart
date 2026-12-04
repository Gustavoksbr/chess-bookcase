import 'package:chess_bookcase/chess/openings.dart';
import 'package:chess_bookcase/db/library_db.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/library_actions.dart';
import 'package:chess_bookcase/main.dart';
import 'package:chess_bookcase/online_import.dart';
import 'package:chess_bookcase/prep/opponents.dart' show migrateOldOpponents;
import 'package:chess_bookcase/screens/board_workspace.dart';
import 'package:chess_bookcase/widgets/explorer_panel.dart';
import 'package:chess_bookcase/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';


const _fallbackPgn = '''[Event "JAISP 2026"]
[Round "2"]
[White "Gustavo Kenzo Salesi"]
[Black "Guilherme Pereira De Almeida"]
[Result "1-0"]

1. e4 d6 2. d4 Nf6 3. Nc3 e5 4. Nf3 Nbd7 5. Bc4 Be7 6. O-O O-O 7. Re1 c6 8. a4
exd4 9. Nxd4 Ne5 10. Ba2 Qc7 11. Bf4 Re8 12. h3 Bd7 13. Qd2 Rad8 14. Rad1 Bf8
15. Kh1 b6 16. Bg5 Be7 17. f4 Ng6 18. e5 dxe5 19. fxe5 Nxe5 20. Qf4 Nh5 21.
Bxf7+ Nxf7 22. Qxc7 Nxg5 23. Rxe7 1-0

[Event "JAISP 2026"]
[Round "1"]
[White "Bruno Henrique Conti"]
[Black "Gustavo Kenzo Salesi"]
[Result "1/2-1/2"]

1. d4 Nf6 2. c4 e6 3. Nc3 Bb4 4. e3 O-O 5. Bd3 d5 6. Nf3 c5 7. O-O dxc4 8. Bxc4
Nbd7 9. a3 Ba5 10. Qe2 cxd4 11. exd4 Nb6 12. Bb3 Nbd5 13. Bg5 h6 14. Bh4 b6 1/2-1/2

[Event "JAISP 2026"]
[Round "3"]
[White "Gustavo Kenzo Salesi"]
[Black "Rafael Souza"]
[Result "0-1"]

1. e4 c5 2. Nf3 d6 3. d4 cxd4 4. Nxd4 Nf6 5. Nc3 a6 6. Be3 e5 7. Nb3 Be6 8. f3
Be7 9. Qd2 O-O 10. O-O-O Nbd7 11. g4 b5 12. g5 b4 0-1
''';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('fluxo principal', (tester) async {
    final logical = tester.view.physicalSize / tester.view.devicePixelRatio;
    final prefix = logical.width >= 400 ? 'grande' : 'pequeno';
    // ignore: avoid_print
    print('Tela: ${logical.width.round()}x${logical.height.round()} dp ($prefix)');
    final errors = <String>[];
    final oldOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final first = details.exceptionAsString().split('\n').first;
      errors.add(first);
      final full = details.toString();
      // ignore: avoid_print
      print('ERRO DE UI: ${full.length > 3000 ? full.substring(0, 3000) : full}');
    };

    await AppSettings.instance.load();
    await Openings.instance.load();
    AppSettings.instance.myNames = 'Gustavo Kenzo Salesi';
    AppSettings.instance.engineOnOpen = false;

    final db = LibraryDb.instance;
    if ((await db.subfolders(null)).isEmpty) {
      var pgn = _fallbackPgn;
      var title = 'JAISP 2026 Votuporanga';
      try {
        final r = await OnlineImporter().fetch(
            'https://www.chess.com/analysis/collection/jaisp-2026-votuporanga-21x2gATWW/2XF871uGSi');
        pgn = r.pgn;
        title = r.title;
        // ignore: avoid_print
        print('Importado do Chess.com: ${r.count} partidas');
      } catch (e) {
        // ignore: avoid_print
        print('Sem Chess.com no emulador ($e); usando PGN local');
      }
      final folderId = await db.insertFolder(Folder(name: title, event: 'JAISP 2026', site: 'Votuporanga'));
      await importPgnText(pgn, folderId);
    }

    // oponente no formato antigo, para conferir a migração para contas especiais
    if (!(await db.allFolders()).any((f) => f.name == 'Fulano (teste)')) {
      final opp = Folder(name: 'Fulano (teste)', kind: 'opponent', color: 5)
        ..meta = '{"lichess":"fulano_teste"}';
      await db.insertFolder(opp);
      final site = await db.ensureFolder(opp.id, 'Lichess');
      final w = await db.ensureFolder(site, 'Brancas');
      final b = await db.ensureFolder(site, 'Pretas');
      await importPgnText(
          '[Event "Rated blitz game"]\n[Site "https://lichess.org/aaaa1111"]\n[White "fulano_teste"]\n'
          '[Black "x"]\n[Result "1-0"]\n\n1. e4 e5 2. Nf3 Nc6 1-0\n',
          w);
      await importPgnText(
          '[Event "Rated blitz game"]\n[Site "https://lichess.org/bbbb2222"]\n[White "y"]\n'
          '[Black "fulano_teste"]\n[Result "0-1"]\n\n1. d4 Nf6 2. c4 e6 0-1\n',
          b);
    }
    await migrateOldOpponents();

    await binding.convertFlutterSurfaceToImage();
    await tester.pumpWidget(const ChessBookcaseApp());
    await _wait(tester, 2);

    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 400));
      await binding.takeScreenshot('${prefix}_$name');
    }

    Future<void> tap(Finder f, {double wait = 1, bool optional = false}) async {
      if (f.evaluate().isEmpty) {
        if (optional) return;
        // ignore: avoid_print
        print('NÃO ENCONTRADO: $f');
        errors.add('não encontrado: $f');
        return;
      }
      await tester.tap(f.first);
      await _wait(tester, wait);
    }

    Finder inBoard(Finder f) => find.descendant(of: find.byType(BoardWorkspace), matching: f);
    Finder inDrawer(Finder f) => find.descendant(of: find.byType(Drawer), matching: f);

    await shot('01_biblioteca');
    await tap(find.text('JAISP 2026 Votuporanga'));
    await shot('02_pasta');

    await tap(find.textContaining('Bruno Henrique Conti'), wait: 3);
    await shot('03_partida_analisar');

    await tap(inBoard(find.byTooltip('Ligar Stockfish')), wait: 8);
    await shot('04_motor');

    // em telas baixas o app mostra só 1 linha e esconde este botão
    await tap(inBoard(find.byTooltip('Mostrar todas as linhas')), wait: 2, optional: true);
    await shot('05_motor_linhas');

    await tap(inBoard(find.byTooltip('Início')));
    await tap(inBoard(find.byTooltip('Explorador (mestres e tablebase)')), wait: 5);
    await shot('06_explorador');
    final handle = find.byKey(const ValueKey('board-resize-handle'));
    if (handle.evaluate().isNotEmpty) {
      await tester.drag(handle, const Offset(0, -160));
      await _wait(tester, 2);
    }
    await shot('06b_tabuleiro_menor');

    await tap(find.descendant(of: find.byType(ExplorerPanel), matching: find.text('d4')), wait: 3);
    await shot('07_variante_rascunho');

    await tap(inBoard(find.byTooltip('Fechar explorador')));
    if (handle.evaluate().isNotEmpty) {
      await tester.drag(handle, const Offset(0, 400));
      await _wait(tester, 1);
    }
    await shot('08_rascunho_sem_explorador');

    await tap(inBoard(find.byTooltip('Tabuleiros abertos')));
    await shot('09_menu_lateral');
    await tap(inDrawer(find.text('Novo tabuleiro (rascunho)')), wait: 6);
    await shot('10_rascunho_novo');

    await tap(inBoard(find.byTooltip('Tabuleiros abertos')));
    await tap(inDrawer(find.textContaining('Bruno Henrique Conti')), wait: 3);
    await tap(inBoard(find.text('Descartar')), wait: 1);
    await tap(inBoard(find.byTooltip('Próxima partida da pasta')), wait: 3);
    await shot('11_proxima_partida');
    await tap(inBoard(find.text('Editar')), wait: 1);
    await shot('12_modo_editar');
    await tap(inBoard(find.byTooltip('Desligar Stockfish')), wait: 1);

    // árvore da pasta do torneio (aba Árvore do explorador)
    AppSettings.instance.treeFolderId = (await db.subfolders(null)).first.folder.id;
    await tap(inBoard(find.byTooltip('Explorador (mestres e tablebase)')), wait: 2);
    await tap(inBoard(find.text('Árvore')), wait: 3);
    await shot('12b_arvore');
    await tap(inBoard(find.byTooltip('Fechar explorador')));

    // editor de posição pelo menu do tabuleiro
    await tap(inBoard(find.byTooltip('Mais opções')));
    await tap(find.text('Montar posição (novo rascunho)'), wait: 2);
    await shot('12c_editor');
    await tester.pageBack();
    await _wait(tester, 1);

    await tap(find.text('Ajustes'));
    await shot('13_ajustes');
    await tap(find.text('Motor de análise (Stockfish)'));
    await shot('14_motor_config');

    // oponente com contas especiais
    await tester.pageBack();
    await _wait(tester, 1);
    await tap(find.text('Biblioteca'));
    for (var i = 0; i < 3 && find.text('Fulano (teste)').evaluate().isEmpty; i++) {
      await tester.pageBack();
      await _wait(tester, 1);
    }
    await tap(find.text('Fulano (teste)'));
    await shot('15_oponente');
    await tap(find.text('Lichess (fulano_teste)'));
    await shot('16_conta');
    await tap(find.textContaining("King's Knight"), wait: 3);
    await shot('16b_partida_baixada');
    await tap(find.text('Editar'));
    await shot('16c_editar_bloqueado');
    await tap(find.text('Biblioteca'));
    await tap(find.text('Pretas'));
    await shot('17_vista_pretas');
    await tester.pageBack();
    await _wait(tester, 1);
    await tester.pageBack();
    await _wait(tester, 1);
    await tap(find.text('Adicionar conta'));
    await tap(find.text('Lichess'));
    await tester.enterText(find.byType(TextField).last, 'DrNykterstein');
    await tap(find.text('Conferir'), wait: 6);
    await shot('18_confirmar_conta');
    await tap(find.text('Não'), optional: true);
    await tap(find.text('Cancelar'), optional: true);
    await tap(find.text('Abrir árvore'));
    await tap(find.text('As duas cores'), wait: 3);
    await shot('19_tabuleiro_arvore');
    await tap(find.text('e4'), wait: 2);
    await shot('20_arvore_e4');
    await tap(find.text('Lances'));
    await shot('21_lances_recolhidos');
    await tap(find.textContaining('Lances ·'), optional: true);

    FlutterError.onError = oldOnError;
    // ignore: avoid_print
    print('ERROS DE UI (${errors.length}): ${errors.toSet().join(' | ')}');
    expect(errors.where((e) => !e.contains('ListTile')), isEmpty, reason: 'erros de interface');
  });
}

Future<void> _wait(WidgetTester tester, double seconds) async {
  final steps = (seconds * 10).round();
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
