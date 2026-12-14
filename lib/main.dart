import 'package:chessground/chessground.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chess/openings.dart';
import 'crash_log.dart';
import 'updater.dart';
import 'screens/welcome_screen.dart';
import 'db/library_db.dart';
import 'lichess_export.dart' show LichessAccount;
import 'prep/opponents.dart' show migrateOldOpponents;
import 'prep/download_service.dart' show DownloadService;
import 'prep/position_index.dart' show PositionIndexer;
import 'screens/board_workspace.dart';
import 'screens/game_screen.dart';
import 'screens/library_screen.dart';
import 'screens/settings_screen.dart';
import 'settings.dart';
import 'theme.dart';
import 'i18n.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CrashLog.init();
  await AppSettings.instance.load();
  setLang(AppSettings.instance.lang ?? (WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'pt' ? 'pt' : 'en'));
  await Openings.instance.load();
  await LibraryDb.instance.backfillIds();
  await migrateOldOpponents();
  await LichessAccount.instance.load();
  PositionIndexer.instance.catchUp(); // índice da árvore, em segundo plano
  DownloadService.instance.init(); // downloads com notificação, continuam com o app fechado
  runApp(const ChessBookcaseApp());
}

class ChessBookcaseApp extends StatelessWidget {
  const ChessBookcaseApp({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, child) => MaterialApp(
        title: tr('Rookcase'),
        debugShowCheckedModeBanner: false,
        theme: buildTheme().copyWith(
          // dicas ao segurar os botões só se o usuário quiser
          tooltipTheme: TooltipThemeData(
            triggerMode: settings.showTooltips ? TooltipTriggerMode.longPress : TooltipTriggerMode.manual,
          ),
        ),
        // trocar o idioma recria as telas (os textos são lidos na construção)
        home: KeyedSubtree(
          key: ValueKey(appLang),
          child: settings.welcomed ? child! : const WelcomeScreen(),
        ),
        // o login do Lichess volta para o app por com.rookcase://oauth/callback?code=…
        onGenerateRoute: (settings) {
          final name = settings.name ?? '';
          if (!LichessAccount.instance.handleCallback(name)) return null;
          return PageRouteBuilder<void>(
            opaque: false,
            pageBuilder: (ctx, _, __) {
              WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(ctx).maybePop());
              return const SizedBox.shrink();
            },
          );
        },
        onUnknownRoute: (settings) => PageRouteBuilder<void>(
          opaque: false,
          pageBuilder: (ctx, _, __) {
            WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(ctx).maybePop());
            return const SizedBox.shrink();
          },
        ),
      ),
      child: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  /// Abre uma partida na aba Tabuleiro.
  static void openGame(BuildContext context, int gameId,
      {List<int> siblings = const [], GameMode mode = GameMode.analysis}) {
    context.findAncestorStateOfType<_HomeShellState>()?._openGame(gameId, siblings, mode);
  }

  /// Abre um rascunho novo na aba Tabuleiro com estes lances.
  static void openDraft(BuildContext context, String movetext, {String startFen = '', String mode = 'edit'}) {
    final shell = context.findAncestorStateOfType<_HomeShellState>();
    if (shell == null) return;
    shell.setState(() {
      shell._index = 1;
      shell._visited.add(1);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      shell._navKeys[1].currentState?.popUntil((r) => r.isFirst);
      shell._workspaceKey.currentState?.newDraft(movetext: movetext, startFen: startFen, mode: mode);
    });
  }

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _visited = <int>{0};
  final _libraryKey = GlobalKey<LibraryScreenState>();
  final _workspaceKey = GlobalKey<BoardWorkspaceState>();
  final _navKeys = List.generate(3, (_) => GlobalKey<NavigatorState>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      checkForUpdateQuietly(context);
      ChessgroundImages.instance.loadAll(
        AppSettings.instance.pieceSet.assets,
        devicePixelRatio: MediaQuery.of(context).devicePixelRatio,
      );
    });
  }

  Widget _root(int i) => switch (i) {
        0 => LibraryScreen(key: _libraryKey),
        1 => BoardWorkspace(key: _workspaceKey),
        _ => const SettingsScreen(),
      };

  void _select(int i) {
    if (i == _index) {
      // tocar de novo na aba volta para o início dela
      _navKeys[i].currentState?.popUntil((r) => r.isFirst);
      if (i == 0) _libraryKey.currentState?.reload();
      return;
    }
    setState(() {
      _index = i;
      _visited.add(i);
    });
    if (i == 0) _libraryKey.currentState?.reload();
  }

  void _openGame(int gameId, List<int> siblings, GameMode mode) {
    setState(() {
      _index = 1;
      _visited.add(1);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _navKeys[1].currentState?.popUntil((r) => r.isFirst);
      _workspaceKey.currentState?.openGame(gameId, siblings: siblings, mode: mode);
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = _navKeys[_index].currentState;
        if (nav != null && nav.canPop()) {
          await nav.maybePop();
        } else if (_index != 0) {
          _select(0);
        } else {
          await SystemNavigator.pop();
        }
      },
      child: Scaffold(
        // cada tela decide se encolhe com o teclado (o tabuleiro não encolhe)
        resizeToAvoidBottomInset: false,
        body: IndexedStack(
          index: _index,
          children: [
            for (var i = 0; i < 3; i++)
              _visited.contains(i)
                  ? Navigator(
                      key: _navKeys[i],
                      onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => _root(i)),
                    )
                  : const SizedBox.shrink(),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          height: 56,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          selectedIndex: _index,
          onDestinationSelected: _select,
          destinations: [
            NavigationDestination(icon: Icon(Icons.collections_bookmark_outlined), label: tr('Biblioteca')),
            NavigationDestination(icon: Icon(Icons.grid_on), label: tr('Tabuleiro')),
            NavigationDestination(icon: Icon(Icons.settings_outlined), label: tr('Ajustes')),
          ],
        ),
      ),
    );
  }
}
