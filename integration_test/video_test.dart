// Vídeo para a Play Store (declaração do serviço em primeiro plano "dataSync"):
// prepara um oponente pelo app, começa o download e deixa o CI sair do app, abrir as
// notificações (o download continua, com o progresso na notificação) e voltar.
//
// O CI grava a tela (adb screenrecord) e reage às marcas "[video] ..." do log.
import 'package:chess_bookcase/chess/openings.dart';
import 'package:chess_bookcase/i18n.dart';
import 'package:chess_bookcase/main.dart';
import 'package:chess_bookcase/prep/download_service.dart';
import 'package:chess_bookcase/prep/opponents.dart';
import 'package:chess_bookcase/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// ignore: avoid_print
void log(String s) => print('[video] $s');

Future<void> settle(WidgetTester t, [double seconds = 1]) async {
  for (var i = 0; i < (seconds * 10).ceil(); i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('vídeo do download em segundo plano', (tester) async {
    await AppSettings.instance.load();
    await Openings.instance.load();
    AppSettings.instance.lang = 'pt';
    AppSettings.instance.welcomed = true;
    AppSettings.instance.engineOnOpen = false;
    setLang('pt');
    DownloadService.instance.init(); // como no app de verdade: download com notificação

    Future<void> tap(Finder f, String what, {double wait = 1.5}) async {
      final h = f.hitTestable();
      if (h.evaluate().isEmpty) {
        log('NÃO ENCONTRADO: $what');
        return;
      }
      await tester.tap(h.first);
      await settle(tester, wait);
    }

    await tester.pumpWidget(const ChessBookcaseApp());
    await settle(tester, 3);
    log('INICIO');

    await tap(find.byType(FloatingActionButton), 'botão +');
    await tap(find.text('Pasta'), 'Pasta');
    await tap(find.text('Preparar contra oponente'), 'Preparar contra oponente', wait: 2);

    await tester.enterText(find.byType(TextField).first, 'Gustavo');
    await settle(tester, 1.5);
    await tap(find.text('Chess.com'), 'ícone do Chess.com', wait: 2);
    await tester.enterText(find.byType(TextField).at(1), 'gustavoksbr');
    // espera as sugestões do Chess.com e escolhe a conta
    for (var i = 0; i < 100; i++) {
      if (find.widgetWithText(ListTile, 'gustavoksbr').hitTestable().evaluate().isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 100));
    }
    await settle(tester, 1);
    await tap(find.widgetWithText(ListTile, 'gustavoksbr'), 'sugestão gustavoksbr', wait: 2.5);
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester, 1);

    await tester.scrollUntilVisible(find.text('Criar e baixar partidas'), 300, scrollable: find.byType(Scrollable).first);
    await settle(tester, 1.5);
    await tap(find.text('Criar e baixar partidas'), 'Criar e baixar partidas', wait: 2);
    // conta já conferida pela lista; se ainda pedir confirmação, confirma
    final ok = find.text('Confirmar');
    if (ok.hitTestable().evaluate().isNotEmpty) await tap(ok, 'Confirmar', wait: 2);

    log('BAIXANDO'); // o CI sai do app, mostra a notificação e volta
    for (var i = 0; i < 60 * 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (i == 40 * 10) log('AINDA BAIXANDO: ${PrepDownloads.instance.allStates.map((s) => s.message).join(' | ')}');
    }
    log('FIM');
  }, timeout: const Timeout(Duration(minutes: 6)));
}
