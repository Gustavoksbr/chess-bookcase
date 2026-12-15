import 'dart:async';

import 'package:flutter/material.dart';

import '../db/library_db.dart';
import '../db/models.dart';
import '../library_actions.dart';
import '../prep/opponents.dart' show PrepDownloads;
import '../theme.dart';
import '../widgets/common.dart';
import 'add_game_screen.dart';
import 'folder_screen.dart';
import '../main.dart';
import '../i18n.dart';

/// Tela inicial: pastas da raiz, partidas recentes e busca.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => LibraryScreenState();
}

class LibraryScreenState extends State<LibraryScreen> {
  final _db = LibraryDb.instance;
  List<FolderSummary> _folders = [];
  List<GameRecord> _games = [];
  List<GameRecord> _recent = [];
  final Map<int?, String> _folderNames = {};
  List<GameRecord>? _results;
  final _search = TextEditingController();
  Timer? _debounce;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    reload();
    PrepDownloads.instance.addListener(_onDownloads);
    _db.changes.addListener(_onDbChange);
  }

  Timer? _dbTimer;

  /// Qualquer gravação na biblioteca (apagar, mover, importar…) atualiza a lista.
  void _onDbChange() {
    _dbTimer?.cancel();
    _dbTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) reload();
    });
  }

  DateTime _lastDlReload = DateTime(0);

  void _onDownloads() {
    // atualiza os contadores no máximo a cada 2 s durante downloads
    final now = DateTime.now();
    if (!mounted || now.difference(_lastDlReload).inSeconds < 2) return;
    _lastDlReload = now;
    reload();
  }

  @override
  void dispose() {
    PrepDownloads.instance.removeListener(_onDownloads);
    _db.changes.removeListener(_onDbChange);
    _dbTimer?.cancel();
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    final folders = await _db.subfolders(null);
    final games = await _db.games(null, sort: 'added');
    final recent = await _db.recentGames(limit: 4);
    for (final g in recent) {
      if (g.folderId != null && !_folderNames.containsKey(g.folderId)) {
        final path = await _db.folderPath(g.folderId);
        _folderNames[g.folderId] = path.map((f) => f.name).join(' › ');
      }
    }
    if (!mounted) return;
    setState(() {
      _folders = folders;
      _games = games;
      _recent = recent;
      _loading = false;
    });
    if (_search.text.trim().isNotEmpty) _runSearch();
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _runSearch);
  }

  Future<void> _runSearch() async {
    final q = _search.text.trim();
    if (q.isEmpty) {
      setState(() => _results = null);
      return;
    }
    final r = await _db.search(q);
    if (mounted) setState(() => _results = r);
  }

  void _openGame(GameRecord g, {List<GameRecord>? siblings}) {
    HomeShell.openGame(context, g.id!, siblings: siblings?.map((e) => e.id!).toList() ?? const []);
  }

  Future<void> _openFolder(Folder f) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FolderScreen(folderId: f.id!)));
    reload();
  }

  Future<void> _add() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddGameScreen(folderId: null)));
    reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Icon(Icons.collections_bookmark_outlined, color: AppColors.accent),
            SizedBox(width: 10),
            Text(tr('Rookcase')),
          ],
        ),
        actions: [
          IconButton(
            tooltip: tr('Nova pasta'),
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: () async {
              final id = await createFolderDialog(context, null);
              if (id != null) reload();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: tr('Nova pasta ou partida'),
        onPressed: _add,
        child: const Icon(Icons.add, size: 28),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: reload,
              child: ListView(
                padding: const EdgeInsets.only(bottom: 96),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: TextField(
                      controller: _search,
                      onChanged: _onSearchChanged,
                      decoration: InputDecoration(
                        hintText: tr('Buscar partidas, jogadores, aberturas…'),
                        prefixIcon: const Icon(Icons.search, color: AppColors.textMuted),
                        fillColor: AppColors.surface,
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: () {
                                  _search.clear();
                                  _runSearch();
                                },
                              ),
                      ),
                    ),
                  ),
                  if (_results != null) ..._buildResults() else ..._buildHome(),
                ],
              ),
            ),
    );
  }

  List<Widget> _buildResults() {
    final r = _results!;
    return [
      SectionHeader(tr('${r.length} resultado${r.length == 1 ? '' : 's'}')),
      for (final g in r) GameTile(game: g, onTap: () => _openGame(g), onLongPress: () => gameActions(context, g, reload)),
      if (r.isEmpty)
        Padding(
          padding: EdgeInsets.all(24),
          child: Text(tr('Nada encontrado.'), textAlign: TextAlign.center),
        ),
    ];
  }

  List<Widget> _buildHome() {
    final empty = _folders.isEmpty && _games.isEmpty;
    return [
      if (_recent.isNotEmpty) ...[
        SectionHeader(tr('Continuar de onde parou')),
        SizedBox(
          height: 96,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            itemCount: _recent.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, i) => _RecentCard(
              game: _recent[i],
              folder: _folderNames[_recent[i].folderId] ?? 'Biblioteca',
              onTap: () => _openGame(_recent[i]),
            ),
          ),
        ),
      ],
      if (empty)
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 0),
          child: Column(
            children: [
              const Icon(Icons.collections_bookmark_outlined, size: 56, color: AppColors.textFaint),
              const SizedBox(height: 16),
              Text(tr('Sua biblioteca está vazia'),
                  style: TextStyle(fontSize: 17, color: AppColors.textStrong, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(
                tr('Crie uma pasta (ex.: "Torneio Floripa 2020") e adicione partidas digitando no tabuleiro ou importando PGN.'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () async {
                  final id = await createFolderDialog(context, null);
                  if (id != null) reload();
                },
                icon: const Icon(Icons.create_new_folder_outlined),
                label: Text(tr('Criar pasta')),
              ),
            ],
          ),
        ),
      if (_folders.isNotEmpty) ...[
        SectionHeader(tr('Pastas'), trailing: FolderSortButton(onChanged: reload)),
        for (final f in _folders)
          FolderTile(
            summary: f,
            onTap: () => _openFolder(f.folder),
            onLongPress: () => folderActions(context, f.folder, reload),
          ),
      ],
      if (_games.isNotEmpty) ...[
        SectionHeader(tr('Partidas sem pasta')),
        for (final g in _games)
          GameTile(
            game: g,
            onTap: () => _openGame(g, siblings: _games),
            onLongPress: () => gameActions(context, g, reload),
          ),
      ],
    ];
  }
}

class _RecentCard extends StatelessWidget {
  const _RecentCard({required this.game, required this.folder, required this.onTap});
  final GameRecord game;
  final String folder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final moves = (game.plyCount + 1) ~/ 2;
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: AppColors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Container(
          width: 172,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(game.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
              const SizedBox(height: 4),
              Text(tr(folder),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
              const SizedBox(height: 4),
              Text(tr(moves > 0 ? '$moves lances' : 'Sem lances'),
                  style: const TextStyle(fontSize: 12, color: AppColors.good)),
            ],
          ),
        ),
      ),
    );
  }
}
