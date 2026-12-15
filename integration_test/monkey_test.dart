// Testes noturnos "como um usuário de verdade":
// 1) jornada completa de quem começa do zero (pasta → colar PGN → comentar → apagar),
//    conferindo que a tela se atualiza sozinha;
// 2) "macaco": toques, rolagens, textos e voltas aleatórias (mas reproduzíveis pela
//    semente) por alguns minutos; qualquer erro de tela derruba o teste e mostra os
//    últimos passos para repetir o problema.
import 'dart:math';

import 'package:chess_bookcase/chess/openings.dart';
import 'package:chess_bookcase/db/library_db.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/i18n.dart';
import 'package:chess_bookcase/library_actions.dart';
import 'package:chess_bookcase/main.dart';
import 'package:chess_bookcase/prep/opponents.dart';
import 'package:chess_bookcase/prep/prep_filter.dart';
import 'package:chess_bookcase/widgets/explorer_panel.dart';
import 'package:chess_bookcase/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// ignore: avoid_print
void log(String s) => print(s);

const _pgn3 = '''[Event "Jornada"]
[White "Ana Souza"]
[Black "Bia Lima"]
[Result "1-0"]

1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 1-0

[Event "Jornada"]
[White "Bia Lima"]
[Black "Ana Souza"]
[Result "0-1"]

1. d4 d5 2. c4 e6 3. Nc3 Nf6 0-1

[Event "Jornada"]
[White "Caio Reis"]
[Black "Ana Souza"]
[Result "1/2-1/2"]

1. c4 e5 2. Nc3 Nf6 1/2-1/2
''';

/// Espera algumas frações de segundo (sem pumpAndSettle: há animações infinitas).
Future<void> settle(WidgetTester t, [double seconds = 1]) async {
  for (var i = 0; i < (seconds * 10).ceil(); i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// Textos que o macaco não toca: apagam dados, saem do app (navegador, e-mail,
/// arquivos, compartilhar) ou fazem downloads longos.
final _avoid = RegExp(
    r'Excluir|Apagar|Remover|Descartar|Desconectar|Conectar|Lichess|Chess\.com|GitHub|Google|FIDE|Atualizar|'
    r'Baixar|Compartilhar|Exportar|Relatar|e-mail|Enviar|Licenças|Código|Verificar|Perfil|Importar|arquivo|'
    r'Procurar|Pausar|Continuar|Trocar|Vincular|Copiar ID|Ver |Abrir no|Preparar|Restaurar|Rede completa|'
    r'Baixar rede|Apagar rede|Montar|Idioma|English|Português',
    caseSensitive: false);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final errors = <String>[];

  setUpAll(() async {
    FlutterError.onError = (details) {
      final first = details.exceptionAsString().split('\n').first;
      // imagens de rede e afins não interessam aqui
      if (first.contains('HTTP request failed') || first.contains('NetworkImage')) return;
      errors.add(first);
      final full = details.toString();
      log('ERRO DE UI: ${full.length > 3000 ? full.substring(0, 3000) : full}');
    };
    await AppSettings.instance.load();
    await Openings.instance.load();
    AppSettings.instance.lang = 'pt';
    AppSettings.instance.welcomed = true;
    AppSettings.instance.engineOnOpen = false;
    setLang('pt');
  });

  testWidgets('jornada: pasta nova, colar PGN, comentar, apagar', (tester) async {
    errors.clear();
    await binding.convertFlutterSurfaceToImage();
    await tester.pumpWidget(const ChessBookcaseApp());
    await settle(tester, 2);

    void expectText(String text, String why) {
      if (find.text(text).evaluate().isEmpty) {
        log('FALHOU: $why');
        errors.add(why);
      }
    }

    Future<void> tap(Finder f, String what, {double wait = 1}) async {
      if (f.evaluate().isEmpty) {
        log('NÃO ENCONTRADO: $what');
        errors.add('não encontrado: $what');
        return;
      }
      await tester.tap(f.first);
      await settle(tester, wait);
    }

    // + › Pasta › Nova pasta
    await tap(find.byTooltip('Nova pasta ou partida'), '+');
    await tap(find.text('Pasta'), 'Pasta');
    await tap(find.text('Nova pasta'), 'Nova pasta');
    await tester.enterText(find.byType(TextField).last, 'Jornada 2026');
    await tap(find.text('Criar'), 'Criar', wait: 2);
    expectText('Jornada 2026', 'a pasta nova não abriu');

    // + › Partida › Colar PGN (3 partidas)
    await tap(find.byTooltip('Nova pasta ou partida'), '+ na pasta');
    await tap(find.text('Partida'), 'Partida');
    await tap(find.text('Colar PGN'), 'Colar PGN');
    await tester.enterText(find.byType(TextField).last, _pgn3);
    await tap(find.text('Importar'), 'Importar', wait: 3);
    expectText('PARTIDAS · 3', 'as 3 partidas coladas não apareceram na pasta');
    await binding.takeScreenshot('jornada_01_pasta');

    // abrir uma partida, comentar e voltar
    await tap(find.textContaining('Caio Reis'), 'partida Caio Reis', wait: 3);
    await tester.longPress(find.text('Nf6').first);
    await settle(tester);
    await tap(find.text('Adicionar comentário'), 'Adicionar comentário');
    await tester.enterText(find.byType(TextField).last, 'Inglesa reversa');
    await tap(find.text('Salvar'), 'Salvar comentário');
    expectText('Inglesa reversa', 'comentário não apareceu');
    await tap(find.text('Biblioteca'), 'aba Biblioteca', wait: 2);

    // apagar uma partida: a lista se atualiza sozinha (sem "fantasma")
    await tester.longPress(find.textContaining('Bia Lima').first);
    await settle(tester);
    await tap(find.text('Excluir partida'), 'Excluir partida');
    await tap(find.widgetWithText(FilledButton, 'Excluir'), 'confirmar exclusão', wait: 2);
    expectText('PARTIDAS · 2', 'a partida apagada continuou na lista');
    await binding.takeScreenshot('jornada_02_depois_de_apagar');

    expect(errors, isEmpty, reason: errors.join('\n'));
  });

  testWidgets('árvore: lances aparecem sem precisar trocar de aba, mesmo depois de reabrir o app',
      (tester) async {
    errors.clear();
    final db = LibraryDb.instance;
    if (!(await db.allFolders()).any((f) => f.name == 'Árvore (teste)')) {
      final opp = await createOpponent(null, 'Árvore (teste)');
      final src = await addSource(opp, 'lichess', 'fulano', PrepFilter());
      final buf = StringBuffer();
      for (var i = 0; i < 6; i++) {
        buf.write('[Event "Rated blitz game"]\n[Site "https://lichess.org/w$i"]\n[White "fulano"]\n[Black "x$i"]\n'
            '[Result "1-0"]\n\n1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 1-0\n\n');
        buf.write('[Event "Rated blitz game"]\n[Site "https://lichess.org/b$i"]\n[White "y$i"]\n[Black "fulano"]\n'
            '[Result "0-1"]\n\n1. d4 Nf6 2. c4 g6 3. Nc3 Bg7 0-1\n\n');
      }
      await importPgnText(buf.toString(), src.id, extraNames: ['fulano']); // como o download faz: sabe quem é o oponente
    }
    await tester.pumpWidget(const ChessBookcaseApp());
    await settle(tester, 2);

    /// Espera o texto aparecer sozinho (sem trocar de aba); falha se demorar.
    Future<bool> waitFor(String text, String why, {double seconds = 8}) async {
      for (var i = 0; i < seconds * 10; i++) {
        if (find.text(text).hitTestable().evaluate().isNotEmpty) return true;
        await tester.pump(const Duration(milliseconds: 100));
      }
      log('FALHOU: $why (não apareceu "$text" em ${seconds}s)');
      errors.add(why);
      return false;
    }

    Future<void> tap(Finder f, String what, {double wait = 1}) async {
      if (f.hitTestable().evaluate().isEmpty) {
        log('NÃO ENCONTRADO: $what');
        errors.add('não encontrado: $what');
        return;
      }
      await tester.tap(f.hitTestable().first);
      await settle(tester, wait);
    }

    await tap(find.text('Biblioteca'), 'aba Biblioteca');
    await tap(find.text('Árvore (teste)'), 'oponente de teste', wait: 2);
    await tap(find.text('Abrir árvore'), 'Abrir árvore');
    await tap(find.text('Brancas').last, 'árvore de brancas', wait: 0.3);
    if (await waitFor('e4', 'árvore de brancas não carregou')) {
      await tap(find.text('e4'), 'lance e4 na árvore', wait: 0.2);
      await waitFor('e5', 'depois de 1.e4 a árvore não mostrou a resposta das pretas', seconds: 4);
    }
    // volta ao início e troca para pretas: a árvore troca sozinha (brancas dele jogam 1.d4)
    await tap(find.byTooltip('Início'), 'ir para o início', wait: 0.3);
    await tap(find.text('Pr'), 'filtro Pretas da árvore', wait: 0.3);
    await waitFor('d4', 'trocar para pretas não atualizou a árvore', seconds: 6);
    await binding.takeScreenshot('arvore_01_pretas');

    // "fechar e abrir o app": esquece o que estava na memória e monta o app de novo
    ExplorerPanel.forgetTrees();
    await tester.pumpWidget(const SizedBox());
    await settle(tester, 0.5);
    await tester.pumpWidget(const ChessBookcaseApp());
    await settle(tester, 2);
    await tap(find.text('Tabuleiro'), 'aba Tabuleiro', wait: 0.3);
    await waitFor('d4', 'depois de reabrir, a árvore ficou carregando', seconds: 10);
    await tap(find.text('Br'), 'filtro Brancas da árvore', wait: 0.3);
    await waitFor('e4', 'depois de reabrir, trocar de cor não atualizou', seconds: 8);
    await binding.takeScreenshot('arvore_02_reaberta');

    expect(errors, isEmpty, reason: errors.join('\n'));
  });

  testWidgets('macaco: uso aleatório por alguns minutos sem erro', (tester) async {
    errors.clear();
    // dados para o macaco mexer
    final db = LibraryDb.instance;
    if (!(await db.allFolders()).any((f) => f.name == 'Macaco')) {
      final id = await db.insertFolder(Folder(name: 'Macaco'));
      await importPgnText(_pgn3, id);
    }
    await tester.pumpWidget(const ChessBookcaseApp());
    await settle(tester, 2);

    const seedEnv = int.fromEnvironment('MONKEY_SEED');
    final seed = seedEnv != 0 ? seedEnv : DateTime.now().millisecondsSinceEpoch % 100000;
    log('MACACO: semente $seed (repita com --dart-define=MONKEY_SEED=$seed)');
    final r = Random(seed);
    final steps = <String>[];
    final end = DateTime.now().add(const Duration(minutes: 6));

    String labelOf(Element e) {
      final parts = <String>[];
      final w = e.widget;
      if (w is IconButton && w.tooltip != null) parts.add(w.tooltip!);
      if (w is FloatingActionButton && w.tooltip != null) parts.add(w.tooltip!);
      e.visitChildElements(_collectText(parts));
      return parts.join(' ').trim();
    }

    // voltar como o usuário: seta do topo, fechar, ou tocar fora de um diálogo/menu
    // (nunca o "voltar" do sistema na tela inicial, que fecharia o app)
    Future<void> back() async {
      for (final f in [find.byType(BackButton), find.byType(CloseButton), find.byTooltip('Back'), find.byTooltip('Voltar')]) {
        final h = f.hitTestable();
        if (h.evaluate().isNotEmpty) {
          await tester.tap(h.first, warnIfMissed: false);
          return;
        }
      }
      final barrier = find.byWidgetPredicate((w) => w is ModalBarrier && w.dismissible);
      if (barrier.evaluate().isNotEmpty) await tester.tapAt(const Offset(8, 60));
    }

    var n = 0;
    while (DateTime.now().isBefore(end) && errors.isEmpty) {
      n++;
      final dice = r.nextDouble();
      String action;
      if (dice < 0.08) {
        action = 'voltar';
        await back();
      } else if (dice < 0.18) {
        final scrolls = find.byType(Scrollable).hitTestable();
        if (scrolls.evaluate().isEmpty) continue;
        final i = r.nextInt(scrolls.evaluate().length);
        final dy = (r.nextBool() ? -1 : 1) * (150.0 + r.nextInt(400));
        action = 'rolar ${dy.round()}';
        await tester.drag(scrolls.at(i), Offset(0, dy), warnIfMissed: false);
      } else if (dice < 0.24 && find.byType(EditableText).hitTestable().evaluate().isNotEmpty) {
        final texts = ['', 'a', 'Teste 123', 'e4 e5', '1. e4 e5 2. Nf3 *', '  ', 'çãõ ♞ 😀', 'x' * 120];
        final t = texts[r.nextInt(texts.length)];
        action = 'digitar "${t.length > 20 ? '${t.substring(0, 20)}…' : t}"';
        await tester.enterText(find.byType(EditableText).hitTestable().first, t);
      } else {
        final cands = find.byWidgetPredicate((w) =>
            (w is InkWell && (w.onTap != null || w.onLongPress != null)) ||
            (w is ButtonStyleButton && w.onPressed != null) ||
            (w is IconButton && w.onPressed != null) ||
            (w is FloatingActionButton && w.onPressed != null)).hitTestable();
        final list = cands.evaluate().where((e) => !_avoid.hasMatch(labelOf(e))).toList();
        if (list.isEmpty) {
          action = 'voltar (nada para tocar)';
          await back();
        } else {
          final e = list[r.nextInt(list.length)];
          final label = labelOf(e);
          final box = e.renderObject;
          if (box is! RenderBox || !box.hasSize) continue;
          final center = box.localToGlobal(box.size.center(Offset.zero));
          if (r.nextDouble() < 0.15) {
            action = 'segurar "$label"';
            await tester.longPressAt(center);
          } else {
            action = 'tocar "$label"';
            await tester.tapAt(center);
          }
        }
      }
      steps.add('$n. $action');
      await settle(tester, 0.6);
      final ex = tester.takeException();
      if (ex != null) errors.add('$ex');
    }

    log('MACACO: $n ações, ${errors.length} erro(s)');
    if (errors.isNotEmpty) {
      log('MACACO: últimos passos antes do erro:\n${steps.skip(max(0, steps.length - 25)).join('\n')}');
      await binding.takeScreenshot('macaco_erro');
    }
    expect(errors, isEmpty, reason: 'semente $seed\n${errors.join('\n')}');
  });
}

ElementVisitor _collectText(List<String> out) {
  void visit(Element e) {
    final w = e.widget;
    if (w is Text && w.data != null) out.add(w.data!);
    if (w is Tooltip && w.message != null) out.add(w.message!);
    if (out.length < 6) e.visitChildElements(visit);
  }

  return visit;
}
