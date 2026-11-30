import 'package:chessground/chessground.dart';
import 'package:flutter/material.dart';

import 'chess/openings.dart';
import 'screens/game_screen.dart';
import 'screens/library_screen.dart';
import 'screens/settings_screen.dart';
import 'settings.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.instance.load();
  await Openings.instance.load();
  runApp(const ChessBookcaseApp());
}

class ChessBookcaseApp extends StatelessWidget {
  const ChessBookcaseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Chess Bookcase',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final _libraryKey = GlobalKey<LibraryScreenState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ChessgroundImages.instance.loadAll(
        AppSettings.instance.pieceSet.assets,
        devicePixelRatio: MediaQuery.of(context).devicePixelRatio,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          LibraryScreen(key: _libraryKey),
          const SettingsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: 64,
        selectedIndex: _index == 0 ? 0 : 2,
        onDestinationSelected: (i) async {
          if (i == 1) {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GameScreen(gameId: null)));
            _libraryKey.currentState?.reload();
            return;
          }
          setState(() => _index = i == 0 ? 0 : 1);
          if (i == 0) _libraryKey.currentState?.reload();
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.collections_bookmark_outlined), label: 'Biblioteca'),
          NavigationDestination(icon: Icon(Icons.grid_on), label: 'Tabuleiro livre'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Ajustes'),
        ],
      ),
    );
  }
}
