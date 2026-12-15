import 'package:chess_bookcase/chess/openings.dart';
import 'package:chess_bookcase/db/library_db.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/library_actions.dart';
import 'package:chess_bookcase/i18n.dart';
import 'package:chess_bookcase/main.dart';
import 'package:chess_bookcase/prep/opponents.dart' show migrateOldOpponents;
import 'package:chess_bookcase/screens/board_workspace.dart';
import 'package:chess_bookcase/widgets/explorer_panel.dart';
import 'package:chess_bookcase/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';


const _fallbackPgn = '''[Event "Torneio Teste"]
[Round "2"]
[White "Ana Souza"]
[Black "Carlos Lima"]
[Result "1-0"]

1. e4 d6 2. d4 Nf6 3. Nc3 e5 4. Nf3 Nbd7 5. Bc4 Be7 6. O-O O-O 7. Re1 c6 8. a4
exd4 9. Nxd4 Ne5 10. Ba2 Qc7 11. Bf4 Re8 12. h3 Bd7 13. Qd2 Rad8 14. Rad1 Bf8
15. Kh1 b6 16. Bg5 Be7 17. f4 Ng6 18. e5 dxe5 19. fxe5 Nxe5 20. Qf4 Nh5 21.
Bxf7+ Nxf7 22. Qxc7 Nxg5 23. Rxe7 1-0

[Event "Torneio Teste"]
[Round "1"]
[White "Pedro Alves"]
[Black "Ana Souza"]
[Result "1/2-1/2"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 d6 8. c3
O-O 9. h3 Na5 10. Bc2 c5 11. d4 Qc7 1/2-1/2

[Event "Torneio Teste"]
[Round "3"]
[White "Ana Souza"]
[Black "Rafael Costa"]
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
    AppSettings.instance.myNames = 'Ana Souza';
    AppSettings.instance.engineOnOpen = false;

    final db = LibraryDb.instance;
    if ((await db.subfolders(null)).isEmpty) {
      const pgn = _fallbackPgn;
      const title = 'Torneio Teste 2026';
      final folderId = await db.insertFolder(Folder(name: title, event: 'Torneio Teste', site: 'Cidade Teste'));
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
    // começa como na primeira abertura: boas-vindas com a escolha do idioma
    AppSettings.instance.lang = null;
    AppSettings.instance.welcomed = false;
    setLang('pt');

    await binding.convertFlutterSurfaceToImage();
    await tester.pumpWidget(const ChessBookcaseApp());
    await _wait(tester, 2);

    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 400));
      await binding.takeScreenshot('${prefix}_$name');
    }

    // voltar sem derrubar o teste se não houver botão de voltar na tela
    Future<void> back() async {
      final b = find.byType(BackButton);
      if (b.evaluate().isEmpty) {
        errors.add('sem botão de voltar');
        return;
      }
      await tester.tap(b.first);
      await _wait(tester, 1);
    }

    Future<void> tap(Finder f, {double wait = 1, bool optional = false}) async {
      bool missing;
      try {
        missing = f.evaluate().isEmpty;
      } on StateError {
        missing = true; // ex.: .last de uma lista vazia
      }
      if (missing) {
        if (optional) return;
        // ignore: avoid_print
        print('NÃO ENCONTRADO: $f');
        errors.add('não encontrado: $f');
        return;
      }
      await tester.tap(f.first);
      await _wait(tester, wait);
    }

    void expectText(String text, String why) {
      if (find.text(text).evaluate().isEmpty) {
        // ignore: avoid_print
        print('FALHOU: $why');
        errors.add(why);
      }
    }

    // ---- boas-vindas: escolher idioma, trocar de novo, começar
    expectText('Escolha o idioma · Choose your language', 'boas-vindas sem a escolha de idioma');
    await shot('00a_idioma');
    await tap(find.text('English'), wait: 2);
    expectText('Get started', 'escolher inglês não mostrou as boas-vindas em inglês');
    await shot('00b_boas_vindas_en');
    await tap(find.widgetWithText(TextButton, 'English'), wait: 2);
    expectText('Escolha o idioma · Choose your language', 'botão de idioma não voltou para a escolha');
    await shot('00c_idioma_de_novo');
    await tap(find.text('Português'), wait: 2);
    expectText('Começar', 'escolher português não mostrou as boas-vindas em português');
    await shot('00d_boas_vindas_pt');
    await tap(find.text('Começar'), wait: 2);
    expectText('Biblioteca', 'Começar não abriu a biblioteca');

    // ---- "+": primeiro Pasta ou Partida, depois as opções de cada
    await tap(find.byTooltip('Nova pasta ou partida'));
    expectText('Pasta', '+ sem a escolha Pasta');
    expectText('Partida', '+ sem a escolha Partida');
    await shot('00e_mais');
    await tap(find.text('Pasta'));
    expectText('Preparar contra oponente', 'opções de pasta incompletas');
    await shot('00f_mais_pasta');
    await tester.tapAt(const Offset(20, 80));
    await _wait(tester, 1);

    Finder inBoard(Finder f) => find.descendant(of: find.byType(BoardWorkspace), matching: f);
    Finder inDrawer(Finder f) => find.descendant(of: find.byType(Drawer), matching: f);

    await shot('01_biblioteca');
    await tap(find.text('Torneio Teste 2026'));
    await shot('02_pasta');

    await tap(find.textContaining('Pedro Alves'), wait: 3);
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
    await tap(inDrawer(find.textContaining('Pedro Alves')), wait: 3);
    await tap(inBoard(find.text('Descartar')), wait: 1);
    await tap(inBoard(find.byTooltip('Próxima partida da pasta')), wait: 3);
    await shot('11_proxima_partida');
    await tap(inBoard(find.text('Editar')), wait: 1);
    await shot('12_modo_editar');
    await tap(inBoard(find.byTooltip('Desligar Stockfish')), wait: 1);

    // comentário de lance: adicionar (com contador), alterar e excluir
    Future<void> longPress(Finder f) async {
      if (f.evaluate().isEmpty) {
        // ignore: avoid_print
        print('NÃO ENCONTRADO: $f');
        errors.add('não encontrado: $f');
        return;
      }
      await tester.longPress(f.first);
      await _wait(tester, 1);
    }

    await longPress(inBoard(find.text('Nf6')));
    await tap(find.text('Adicionar comentário'));
    await tester.enterText(find.byType(TextField).last, 'Pirc: plano com e5');
    await _wait(tester, 1);
    expectText('18/500', 'contador de caracteres do comentário');
    await shot('12a_comentario');
    await tap(find.text('Salvar'));
    expectText('Pirc: plano com e5', 'comentário não apareceu na lista de lances');
    await longPress(inBoard(find.text('Nf6')));
    expectText('Alterar comentário', 'menu do lance sem "Alterar comentário"');
    await tap(find.text('Excluir comentário'));
    if (find.text('Pirc: plano com e5').evaluate().isNotEmpty) errors.add('comentário não foi excluído');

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
    await back();
    await _wait(tester, 1);

    await tap(find.text('Ajustes'));
    await shot('13_ajustes');
    await tap(find.text('Motor de análise (Stockfish)'));
    await shot('14_motor_config');

    // oponente com contas especiais
    await back();
    await _wait(tester, 1);
    await tap(find.text('Biblioteca'));
    for (var i = 0; i < 3 && find.text('Fulano (teste)').evaluate().isEmpty; i++) {
      await back();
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
    await back();
    await _wait(tester, 1);
    await back();
    await _wait(tester, 1);
    await tap(find.text('Abrir árvore'));
    await tap(find.text('As duas cores'), wait: 3);
    // a árvore é montada em segundo plano: espera os lances aparecerem
    for (var i = 0; i < 20 && find.text('e4').evaluate().isEmpty; i++) {
      await _wait(tester, 1);
    }
    await shot('19_tabuleiro_arvore');
    await tap(find.text('e4'), wait: 2);
    await shot('20_arvore_e4');
    await tap(find.text('Lances'));
    await shot('21_lances_recolhidos');
    await tap(find.textContaining('Lances ·'), optional: true);


    // =====================================================================
    // JORNADA DE UM USUÁRIO REAL: criar pasta pelo +, colar PGN, apagar uma partida
    // (a lista tem que se atualizar sozinha), comentar, apagar a pasta rolando o menu,
    // trocar o idioma e voltar. Cada passo confere o resultado na tela.
    // =====================================================================
    Future<void> toLibraryRoot() async {
      await tap(find.text('Biblioteca'), optional: true);
      for (var i = 0; i < 6 && find.byTooltip('Nova pasta ou partida').evaluate().isEmpty; i++) {
        if (find.byType(BackButton).evaluate().isEmpty) break;
        await back();
      }
      // na raiz o + existe e não há botão de voltar
      for (var i = 0; i < 6 && find.byType(BackButton).evaluate().isNotEmpty; i++) {
        await back();
      }
    }

    Future<void> scrollTo(Finder f) async {
      try {
        await tester.scrollUntilVisible(f, 250, scrollable: find.byType(Scrollable).last, maxScrolls: 30);
      } catch (_) {}
      await _wait(tester, 0.5);
    }

    void expectNoText(String text, String why) {
      if (find.textContaining(text).evaluate().isNotEmpty) {
        // ignore: avoid_print
        print('FALHOU: $why');
        errors.add(why);
      }
    }

    await toLibraryRoot();
    await shot('j01_biblioteca');

    // 1) + › Pasta › Nova pasta
    await tap(find.byTooltip('Nova pasta ou partida'));
    await tap(find.text('Pasta'));
    await tap(find.text('Nova pasta'));
    await tester.enterText(find.byType(TextField).last, 'Jornada');
    await tap(find.text('Criar'), wait: 2);
    expectText('Jornada', 'a pasta nova não abriu');
    await shot('j02_pasta_nova');

    // 2) + › Partida › Colar PGN (o PGN já está copiado, como faria um usuário)
    await Clipboard.setData(const ClipboardData(text: _fallbackPgn));
    await tap(find.byTooltip('Nova pasta ou partida'));
    await tap(find.text('Partida'));
    await shot('j03_mais_partida');
    await tap(find.text('Colar PGN'));
    // no emulador o app nem sempre consegue ler a área de transferência: cola à mão
    await tester.enterText(find.byType(TextField).last, _fallbackPgn);
    await tap(find.text('Importar'), wait: 3);
    if (find.textContaining('Pedro Alves').evaluate().isEmpty) {
      // ignore: avoid_print
      print('FALHOU: as partidas coladas não apareceram na pasta');
      errors.add('as partidas coladas não apareceram na pasta');
    }
    await shot('j04_coladas');

    // 3) apagar uma partida: some da lista na hora, sem puxar para atualizar
    await longPress(find.textContaining('Pedro Alves'));
    await tap(find.text('Excluir partida'));
    await tap(find.text('Excluir').last, wait: 2);
    expectNoText('Pedro Alves', 'partida apagada continuou na lista (fantasma)');
    await shot('j05_apagada');

    // 4) abrir outra partida, comentar um lance, voltar: a pasta continua certa
    await tap(find.textContaining('Rafael Costa'), wait: 3);
    await longPress(inBoard(find.text('c5')));
    await tap(find.text('Adicionar comentário'));
    await tester.enterText(find.byType(TextField).last, 'Siciliana Najdorf');
    await tap(find.text('Salvar'));
    expectText('Siciliana Najdorf', 'comentário da jornada não apareceu');
    await back();
    await _wait(tester, 1);
    expectText('Jornada', 'voltar da partida não voltou para a pasta');

    // 5) apagar a pasta pelo ⋮, rolando o menu até "Excluir pasta"
    await tap(find.byTooltip('Mais opções da pasta'));
    await scrollTo(find.text('Excluir pasta'));
    await shot('j06_menu_pasta');
    await tap(find.text('Excluir pasta'));
    await tap(find.text('Excluir').last, wait: 2);
    await toLibraryRoot();
    expectNoText('Jornada', 'pasta apagada continuou na biblioteca');
    await shot('j07_pasta_apagada');

    // 6) trocar para inglês e voltar para português pelos Ajustes
    await tap(find.text('Ajustes'));
    await scrollTo(find.text('Idioma'));
    await tap(find.text('Português'));
    await tap(find.text('English'), wait: 2);
    expectText('Library', 'trocar para inglês não mudou a interface');
    await shot('j08_ingles');
    await tap(find.text('Settings'));
    await scrollTo(find.text('Language'));
    await tap(find.text('English'));
    await tap(find.text('Português'), wait: 2);
    expectText('Biblioteca', 'voltar para português não funcionou');
    await tap(find.text('Biblioteca'));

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
