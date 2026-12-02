import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../library_actions.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../prep/opponents.dart';
import '../prep/prep_filter.dart';
import 'add_game_screen.dart';
import 'game_screen.dart' show GameMode;
import 'opponent_screen.dart';
import 'folder_info_screen.dart';
import '../main.dart';

class FolderScreen extends StatefulWidget {
  const FolderScreen({super.key, required this.folderId});
  final int folderId;

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  final _db = LibraryDb.instance;
  Folder? _folder;
  List<Folder> _path = [];
  List<FolderSummary> _subs = [];
  List<GameRecord> _games = [];
  bool _fabOpen = false;

  String get _sort => AppSettings.instance.folderSort;

  @override
  void initState() {
    super.initState();
    _load();
    PrepDownloads.instance.addListener(_onDownloads);
  }

  @override
  void dispose() {
    PrepDownloads.instance.removeListener(_onDownloads);
    super.dispose();
  }

  DateTime _lastDlReload = DateTime(0);

  void _onDownloads() {
    final now = DateTime.now();
    if (!mounted || now.difference(_lastDlReload).inSeconds < 2) return;
    _lastDlReload = now;
    _load();
  }

  Future<void> _load() async {
    final f = await _db.folder(widget.folderId);
    if (f == null) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final path = await _db.folderPath(widget.folderId);
    final subs = await _db.subfolders(widget.folderId);
    final games = await _db.games(widget.folderId, sort: _sort);
    if (!mounted) return;
    setState(() {
      _folder = f;
      _path = path;
      _subs = subs;
      _games = games;
    });
  }

  void _openGame(GameRecord g) {
    HomeShell.openGame(context, g.id!, siblings: _games.map((e) => e.id!).toList());
  }

  Future<void> _openFolder(Folder f) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FolderScreen(folderId: f.id!)));
    _load();
  }

  Future<void> _editInfo() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FolderInfoScreen(folder: _folder!)));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final f = _folder;
    final parentNames = _path.length > 1 ? _path.sublist(0, _path.length - 1).map((e) => e.name).join(' › ') : '';
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(parentNames.isEmpty ? 'Biblioteca ›' : 'Biblioteca › $parentNames ›',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted, fontWeight: FontWeight.w400)),
            Text(f?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
        actions: [
          if (f != null)
            IconButton(
              tooltip: 'Mais opções da pasta',
              icon: const Icon(Icons.more_vert),
              onPressed: () => folderActions(context, f, _load),
            ),
        ],
      ),
      floatingActionButton: f == null ? null : _fab(),
      body: f == null
          ? const Center(child: CircularProgressIndicator())
          : GestureDetector(
              onTap: _fabOpen ? () => setState(() => _fabOpen = false) : null,
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.only(top: 12, bottom: 240),
                  children: [
                    _infoCard(f),
                    if (_subs.isNotEmpty) ...[
                      const SectionHeader('Subpastas'),
                      for (final s in _subs)
                        FolderTile(
                          summary: s,
                          compact: true,
                          onTap: () => _openFolder(s.folder),
                          onLongPress: () => folderActions(context, s.folder, _load),
                        ),
                    ],
                    SectionHeader(
                      'Partidas · ${_games.length}',
                      trailing: PopupMenuButton<String>(
                        initialValue: _sort,
                        onSelected: (v) {
                          AppSettings.instance.folderSort = v;
                          _load();
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'round', child: Text('Por rodada')),
                          PopupMenuItem(value: 'date', child: Text('Por data')),
                          PopupMenuItem(value: 'added', child: Text('Adicionadas por último')),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                switch (_sort) {
                                  'date' => 'Por data',
                                  'added' => 'Recentes',
                                  _ => 'Por rodada',
                                },
                                style: const TextStyle(color: AppColors.accent, fontSize: 13),
                              ),
                              const Icon(Icons.expand_more, size: 18, color: AppColors.accent),
                            ],
                          ),
                        ),
                      ),
                    ),
                    for (final g in _games)
                      GameTile(game: g, onTap: () => _openGame(g), onLongPress: () => gameActions(context, g, _load)),
                    if (_games.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('Nenhuma partida aqui ainda. Toque em + Partida.',
                            textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _fab() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        FloatingActionButton.extended(
          heroTag: 'sub',
          backgroundColor: AppColors.surface2,
          foregroundColor: AppColors.textStrong,
          onPressed: () async {
            final id = await createFolderDialog(context, widget.folderId);
            if (id != null) _load();
          },
          icon: const Icon(Icons.create_new_folder_outlined),
          label: const Text('Nova subpasta'),
        ),
        const SizedBox(height: 12),
        if (!(_folder?.isOpponent ?? false)) ...[
          FloatingActionButton.extended(
            heroTag: 'next',
            backgroundColor: AppColors.good,
            onPressed: _nextRound,
            icon: const Icon(Icons.flash_on),
            label: Text('Rodada ${_nextRoundNumber()}'),
          ),
          const SizedBox(height: 12),
        ],
        FloatingActionButton.extended(
          heroTag: 'game',
          onPressed: () async {
            await Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => AddGameScreen(folderId: widget.folderId)));
            _load();
          },
          icon: const Icon(Icons.add),
          label: const Text('Partida'),
        ),
      ],
    );
  }

  int _nextRoundNumber() {
    var max = 0;
    for (final g in _games) {
      final m = RegExp(r'\d+').firstMatch(g.round);
      if (m != null) max = math.max(max, int.parse(m.group(0)!));
    }
    return max + 1;
  }

  /// "Próxima partida do torneio": rodada numerada, dados da pasta herdados;
  /// só falta o adversário e a cor.
  Future<void> _nextRound() async {
    final round = _nextRoundNumber();
    final name = TextEditingController();
    final elo = TextEditingController();
    var side = 'white';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Rodada $round'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Adversário'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: elo,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Rating dele (opcional)'),
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'white', label: Text('Joguei de brancas')),
                ButtonSegment(value: 'black', label: Text('De pretas')),
              ],
              selected: {side},
              onSelectionChanged: (v) => setD(() => side = v.first),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Começar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final me = splitNames(AppSettings.instance.myNames).firstOrNull ?? 'Eu';
    final opp = name.text.trim();
    final g = await createGame(widget.folderId);
    g
      ..round = '$round'
      ..mySide = side
      ..white = side == 'white' ? me : opp
      ..black = side == 'white' ? opp : me
      ..whiteElo = side == 'white' ? '' : elo.text.trim()
      ..blackElo = side == 'white' ? elo.text.trim() : ''
      ..date = pgnDateFrom(DateTime.now());
    await LibraryDb.instance.updateGame(g);
    if (!mounted) return;
    HomeShell.openGame(context, g.id!, mode: GameMode.edit);
  }

  Widget _infoCard(Folder f) {
    final items = <(String, String)>[
      if (f.event.isNotEmpty) ('Evento', f.event),
      if (f.site.isNotEmpty) ('Local', f.site),
      if (f.dateStart.isNotEmpty)
        ('Datas', f.dateEnd.isEmpty ? displayDate(f.dateStart) : '${displayDate(f.dateStart)} – ${displayDate(f.dateEnd)}'),
      if (f.timeControl.isNotEmpty) ('Ritmo', f.timeControl),
    ];
    final scored = _games.where((g) => g.myScore != null).toList();
    final points = scored.fold<double>(0, (s, g) => s + g.myScore!);
    final w = scored.where((g) => g.myScore == 1).length;
    final d = scored.where((g) => g.myScore == 0.5).length;
    final l = scored.where((g) => g.myScore == 0).length;
    String fmt(double p) {
      final whole = p.floor();
      final half = p - whole >= 0.5;
      return half ? (whole == 0 ? '½' : '$whole½') : '$whole';
    }

    return Panel(
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: Text('INFORMAÇÕES DA PASTA', style: sectionLabelStyle)),
              TextButton(onPressed: _editInfo, child: const Text('Editar')),
            ],
          ),
          if (items.isEmpty)
            const Text('Adicione evento, local, datas e ritmo para preencher as partidas automaticamente.',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted))
          else
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                for (final (k, v) in items)
                  Text.rich(TextSpan(children: [
                    TextSpan(text: '$k ', style: const TextStyle(color: AppColors.textMuted)),
                    TextSpan(text: v, style: const TextStyle(color: AppColors.textStrong)),
                  ]), style: const TextStyle(fontSize: 13)),
              ],
            ),
          if (scored.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _pill('Placar ${fmt(points)} / ${scored.length}'),
                _pill('+$w =$d −$l'),
              ],
            ),
          ],
          if (f.isOpponent) ..._opponentActions(f),
          if (f.notes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(f.notes, style: const TextStyle(fontSize: 13)),
          ],
        ],
      ),
    );
  }

  List<Widget> _opponentActions(Folder f) {
    final acc = OpponentAccounts.of(f);
    final dl = PrepDownloads.instance;
    return [
      const SizedBox(height: 8),
      Text(
        [
          if (acc.chesscom.isNotEmpty) 'Chess.com: ${acc.chesscom}',
          if (acc.lichess.isNotEmpty) 'Lichess: ${acc.lichess}',
        ].join(' · '),
        style: const TextStyle(fontSize: 12.5, color: AppColors.textStrong),
      ),
      const SizedBox(height: 6),
      InkWell(
        onTap: () async {
          if (await editFolderFilter(context, f)) setState(() {});
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            const Icon(Icons.filter_list, size: 16, color: AppColors.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text(folderFilter(f).summary(),
                  style: const TextStyle(fontSize: 12.5, color: AppColors.accent)),
            ),
          ]),
        ),
      ),
      if (filterChangedSinceDownload(f))
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Text('O filtro mudou desde o último download — toque em Atualizar para trazer o restante.',
              style: TextStyle(fontSize: 12, color: AppColors.analysis)),
        ),
      ListenableBuilder(
        listenable: dl,
        builder: (context, _) {
          final st = dl.stateOf(f.id!);
          if (st == null) return const SizedBox.shrink();
          if (!st.running) {
            // terminou: recarrega a lista uma vez
            if (_lastDone != st) {
              _lastDone = st;
              WidgetsBinding.instance.addPostFrameCallback((_) => _load());
            }
          }
          return Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(children: [
              if (st.running)
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
              else
                Icon(st.errors.isEmpty ? Icons.check : Icons.error_outline,
                    size: 16, color: st.errors.isEmpty ? AppColors.good : AppColors.loss),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [st.message, ...st.errors].join('\n'),
                  style: TextStyle(fontSize: 12, color: st.errors.isEmpty ? AppColors.text : AppColors.loss),
                ),
              ),
            ]),
          );
        },
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        ListenableBuilder(
          listenable: dl,
          builder: (context, _) => OutlinedButton.icon(
            onPressed: dl.isRunning(f.id!) ? null : () => dl.start(f),
            icon: const Icon(Icons.sync, size: 18),
            label: Text(dl.isRunning(f.id!) ? 'Baixando…' : 'Atualizar partidas'),
          ),
        ),
        FilledButton.icon(
          onPressed: () async {
            final color = await showModalBottomSheet<String>(
              context: context,
              showDragHandle: true,
              builder: (ctx) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text('Árvore com ele jogando de…', style: TextStyle(fontSize: 16)),
                  ),
                  ListTile(
                      leading: const ColorSwatchBox(white: true, size: 18),
                      title: const Text('Brancas'),
                      onTap: () => Navigator.pop(ctx, 'white')),
                  ListTile(
                      leading: const ColorSwatchBox(white: false, size: 18),
                      title: const Text('Pretas'),
                      onTap: () => Navigator.pop(ctx, 'black')),
                  ListTile(
                      leading: const Icon(Icons.all_inclusive),
                      title: const Text('As duas cores'),
                      onTap: () => Navigator.pop(ctx, '')),
                ]),
              ),
            );
            if (color == null || !mounted) return;
            await openTreeOnBoard(context, f, color);
          },
          icon: const Icon(Icons.account_tree_outlined, size: 18),
          label: const Text('Abrir árvore no tabuleiro'),
        ),
      ]),
    ];
  }

  DownloadState? _lastDone;

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(4)),
        child: Text(text, style: const TextStyle(fontSize: 12, color: AppColors.textStrong)),
      );
}
