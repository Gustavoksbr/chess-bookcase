import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../folder_defaults.dart';
import '../library_actions.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../prep/opponents.dart';
import '../prep/prep_filter.dart';
import '../prep/otb_search.dart' show FoundTour;
import '../prep/views.dart';
import '../widgets/view_chips.dart';
import 'add_game_screen.dart';
import 'opponent_screen.dart';
import 'fide_screens.dart';
import 'folder_info_screen.dart';
import '../main.dart';
import '../i18n.dart';

class FolderScreen extends StatefulWidget {
  const FolderScreen({super.key, required this.folderId, this.colorView});
  final int folderId;

  /// Numa fonte (Chess.com/Lichess): mostra só as partidas em que ele jogou com esta cor.
  final String? colorView;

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
  int _whites = 0, _blacks = 0, _whitesAll = 0, _blacksAll = 0, _totalGames = 0;
  Folder? _scope; // onde ficam os filtros de ver desta pasta (null = esta pasta não filtra)
  String? _conflict;

  bool get _isSource => _folder?.kind == 'source';

  String get _sort => AppSettings.instance.folderSort;

  @override
  void initState() {
    super.initState();
    _load();
    PrepDownloads.instance.addListener(_onDownloads);
    _db.changes.addListener(_onDbChange);
  }

  @override
  void dispose() {
    PrepDownloads.instance.removeListener(_onDownloads);
    _db.changes.removeListener(_onDbChange);
    _dbTimer?.cancel();
    super.dispose();
  }

  Timer? _dbTimer;
  bool _closing = false;

  /// Qualquer gravação na biblioteca (apagar, mover, importar…) atualiza a pasta.
  void _onDbChange() {
    _dbTimer?.cancel();
    _dbTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _load();
    });
  }

  DateTime _lastDlReload = DateTime(0);

  void _onDownloads() {
    final now = DateTime.now();
    if (!mounted || now.difference(_lastDlReload).inSeconds < 2) return;
    _lastDlReload = now;
    _load();
  }

  Future<void> _load() async {
    if (_closing) return;
    final f = await _db.folder(widget.folderId);
    if (f == null) {
      // pasta apagada: fecha uma vez só (o aviso de mudança e o menu chamam juntos)
      if (mounted && !_closing) {
        _closing = true;
        Navigator.of(context).pop();
      }
      return;
    }
    final path = await _db.folderPath(widget.folderId);
    var subs = await _db.subfolders(widget.folderId);
    var games = await _db.games(widget.folderId, sort: _sort);
    var whites = 0, blacks = 0, whitesAll = 0, blacksAll = 0;
    final folders = {for (final x in path) x.id!: x};
    // filtro de ver (do oponente, ou da própria pasta); a Prep e pastas dentro do oponente não filtram
    final scope = await viewScope(f);
    final applies = f.isOpponent || f.kind == 'source' || scope.id == f.id;
    final view = applies ? (activeFilter(scope)..color = '') : PrepFilter();
    final all = games;
    if (!view.isEmpty) games = games.where((g) => view.matches(g, colorOfGame(g, folders))).toList();
    final conflict = applies ? await viewConflict(f, view) : null;
    if (f.kind == 'source') {
      final sides = {for (final g in all) g.id: colorOfGame(g, folders)};
      whitesAll = sides.values.where((c) => c == 'white').length;
      blacksAll = sides.values.where((c) => c == 'black').length;
      whites = games.where((g) => sides[g.id] == 'white').length;
      blacks = games.where((g) => sides[g.id] == 'black').length;
      if (widget.colorView != null) {
        games = games.where((g) => sides[g.id] == widget.colorView).toList();
        subs = [];
      }
    }
    if (!mounted) return;
    setState(() {
      _scope = applies ? scope : null;
      _conflict = conflict;
      _totalGames = all.length;
      _whitesAll = whitesAll;
      _blacksAll = blacksAll;
      _whites = whites;
      _blacks = blacks;
      _folder = f;
      _path = path;
      _subs = subs;
      _games = games;
    });
  }

  void _openGame(GameRecord g) {
    HomeShell.openGame(context, g.id!, siblings: _games.map((e) => e.id!).toList());
  }

  Future<void> _openFolder(Folder f, {String? colorView}) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => FolderScreen(folderId: f.id!, colorView: colorView)));
    _load();
  }

  String get _viewName => widget.colorView == 'white' ? 'Brancas' : 'Pretas';

  Future<void> _editInfo() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FolderInfoScreen(folder: _folder!)));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final f = _folder;
    final crumbs = widget.colorView != null ? _path : (_path.length > 1 ? _path.sublist(0, _path.length - 1) : <Folder>[]);
    final parentNames = crumbs.map((e) => e.name).join(' › ');
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr(parentNames.isEmpty ? 'Biblioteca ›' : 'Biblioteca › $parentNames ›'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted, fontWeight: FontWeight.w400)),
            Text(tr(widget.colorView != null ? '$_viewName (vista automática)' : f?.name ?? ''),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ),
        actions: [
          // criar subpasta fica no topo (como "Nova pasta" na biblioteca); o + é só para partidas
          if (f != null && widget.colorView == null && !_isSource)
            IconButton(
              tooltip: tr('Nova subpasta'),
              icon: const Icon(Icons.create_new_folder_outlined),
              onPressed: () async {
                final id = await createFolderDialog(context, widget.folderId);
                if (id != null) _load();
              },
            ),
          if (f != null && widget.colorView == null)
            IconButton(
              tooltip: tr('Mais opções da pasta'),
              icon: const Icon(Icons.more_vert),
              onPressed: () => folderActions(context, f, _load),
            ),
        ],
      ),
      floatingActionButton: f == null || _isSource ? null : _fab(),
      body: f == null
          ? const Center(child: CircularProgressIndicator())
          : GestureDetector(
              onTap: _fabOpen ? () => setState(() => _fabOpen = false) : null,
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.only(top: 12, bottom: 170),
                  children: [
                    if (widget.colorView != null)
                      _viewNote()
                    else if (_isSource)
                      _sourceCard(f)
                    else
                      _infoCard(f),
                    if (_scope != null && (_totalGames > 0 || f.isOpponent || _isSource)) ...[
                      ViewChips(scope: _scope!, from: f, onChanged: _load),
                      if (_conflict != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                          child: Text(tr(_conflict!), style: const TextStyle(fontSize: 12, color: AppColors.analysis)),
                        ),
                      if (_games.length != _totalGames)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                          child: Text(tr('Mostrando ${_games.length} de $_totalGames partidas (filtro de ver; nada foi apagado).'),
                              style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                        ),
                    ],
                    if (_isSource && widget.colorView == null) ...[
                      SectionHeader(tr('Vistas por cor')),
                      _viewTile(f, 'white', _whites, _whitesAll),
                      _viewTile(f, 'black', _blacks, _blacksAll),
                    ],
                    if (_subs.isNotEmpty) ...[
                      SectionHeader(tr('Subpastas'), trailing: FolderSortButton(onChanged: _load)),
                      for (final s in _subs)
                        FolderTile(
                          summary: s,
                          compact: true,
                          onTap: () => _openFolder(s.folder),
                          onLongPress: () => folderActions(context, s.folder, _load),
                        ),
                    ],
                    SectionHeader(
                      tr('Partidas · ${_games.length}'),
                      trailing: PopupMenuButton<String>(
                        initialValue: _sort,
                        onSelected: (v) {
                          AppSettings.instance.folderSort = v;
                          _load();
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(value: 'round', child: Text(tr('Por rodada'))),
                          PopupMenuItem(value: 'date', child: Text(tr('Por data'))),
                          PopupMenuItem(value: 'added', child: Text(tr('Adicionadas por último'))),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                tr(switch (_sort) {
                                  'date' => 'Por data',
                                  'added' => 'Recentes',
                                  _ => 'Por rodada',
                                }),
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
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                            tr(_isSource
                                ? 'Nenhuma partida ainda. Toque em Atualizar para baixar.'
                                : 'Nenhuma partida aqui ainda. Toque em + Partida.'),
                            textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted)),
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
          heroTag: 'game',
          onPressed: () async {
            await Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => AddGameScreen(folderId: widget.folderId)));
            _load();
          },
          icon: const Icon(Icons.add),
          label: Text(tr('Partida')),
        ),
      ],
    );
  }

  Widget _infoCard(Folder f) {
    final items = <(String, String)>[
      if (f.event.isNotEmpty) ('Evento', f.event),
      if (f.site.isNotEmpty) ('Local', f.site),
      if (f.dateStart.isNotEmpty)
        ('Datas', f.dateEnd.isEmpty ? displayDate(f.dateStart) : '${displayDate(f.dateStart)} – ${displayDate(f.dateEnd)}'),
      if (FolderDefaults.of(f).timeLabel.isNotEmpty) ('Ritmo', FolderDefaults.of(f).timeLabel),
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
              Expanded(child: Text(tr('INFORMAÇÕES DA PASTA'), style: sectionLabelStyle)),
              TextButton(onPressed: _editInfo, child: Text(tr('Configurar'))),
            ],
          ),
          if (items.isEmpty)
            Text(tr('Adicione evento, local, datas e ritmo para preencher as partidas automaticamente.'),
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

  List<Folder> get _sources => _subs.map((e) => e.folder).where((x) => x.kind == 'source').toList();

  List<Widget> _opponentActions(Folder f) {
    final dl = PrepDownloads.instance;
    final sources = _sources;
    return [
      FideCard(folder: f, onChanged: _load),
      const SizedBox(height: 4),
      Text(
        tr(sources.isEmpty
            ? 'Nenhuma conta ainda: adicione uma do Chess.com ou do Lichess.'
            : 'Contas: ${sources.map((s) => s.name).join(' · ')}'),
        style: const TextStyle(fontSize: 12.5, color: AppColors.textStrong),
      ),
      if (sources.any(sourceFilterChanged))
        Padding(
          padding: EdgeInsets.only(top: 2),
          child: Text(tr('Um filtro mudou desde o último download — toque em Atualizar para trazer o restante.'),
              style: TextStyle(fontSize: 12, color: AppColors.analysis)),
        ),
      _downloadStatus(f),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        ListenableBuilder(
          listenable: dl,
          builder: (context, _) => _syncButton(f, sources.isEmpty, 'Atualizar tudo'),
        ),
        OutlinedButton.icon(
          onPressed: () async {
            if (await addSourceFlow(context, f)) _load();
          },
          icon: const Icon(Icons.add, size: 18),
          label: Text(tr('Adicionar conta')),
        ),
        _treeButton(f),
      ]),
    ];
  }

  /// Atualizar → (baixando) Pausar → (pausado) Continuar.
  Widget _syncButton(Folder f, bool disabled, String label) {
    final dl = PrepDownloads.instance;
    final st = dl.stateOf(f.id!);
    if (dl.isRunning(f.id!)) {
      final pausing = st?.pauseRequested ?? false;
      return OutlinedButton.icon(
        onPressed: pausing ? null : () => dl.pause(f.id!),
        icon: const Icon(Icons.pause, size: 18),
        label: Text(tr(pausing ? 'Pausando…' : 'Pausar')),
      );
    }
    return OutlinedButton.icon(
      onPressed: disabled ? null : () => dl.start(f),
      icon: Icon(dl.isPaused(f.id!) ? Icons.play_arrow : Icons.sync, size: 18),
      label: Text(tr(dl.isPaused(f.id!) ? 'Continuar' : label)),
    );
  }

  Widget _downloadStatus(Folder f) {
    final dl = PrepDownloads.instance;
    return ListenableBuilder(
      listenable: dl,
      builder: (context, _) {
        final st = dl.stateOf(f.id!);
        if (st == null) return const SizedBox.shrink();
        if (!st.running && _lastDone != st) {
          // terminou: recarrega a lista uma vez
          _lastDone = st;
          WidgetsBinding.instance.addPostFrameCallback((_) => _load());
        }
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            if (st.running)
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
            else
              Icon(
                  st.paused
                      ? Icons.pause_circle_outline
                      : st.errors.isEmpty
                          ? Icons.check
                          : Icons.error_outline,
                  size: 16,
                  color: st.paused
                      ? AppColors.analysis
                      : st.errors.isEmpty
                          ? AppColors.good
                          : AppColors.loss),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tr([st.message, ...st.errors].join('\n')),
                style: TextStyle(fontSize: 12, color: st.errors.isEmpty ? AppColors.text : AppColors.loss),
              ),
            ),
          ]),
        );
      },
    );
  }

  Widget _treeButton(Folder f) => FilledButton.icon(
        onPressed: () async {
          final color = await showModalBottomSheet<String>(
            context: context,
            showDragHandle: true,
            builder: (ctx) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(tr('Árvore com ele jogando de…'), style: TextStyle(fontSize: 16)),
                ),
                ListTile(
                    leading: const ColorSwatchBox(white: true, size: 18),
                    title: Text(tr('Brancas')),
                    onTap: () => Navigator.pop(ctx, 'white')),
                ListTile(
                    leading: const ColorSwatchBox(white: false, size: 18),
                    title: Text(tr('Pretas')),
                    onTap: () => Navigator.pop(ctx, 'black')),
                ListTile(
                    leading: const Icon(Icons.all_inclusive),
                    title: Text(tr('As duas cores')),
                    onTap: () => Navigator.pop(ctx, '')),
              ]),
            ),
          );
          if (color == null || !mounted) return;
          await openTreeOnBoard(context, f, color);
        },
        icon: const Icon(Icons.account_tree_outlined, size: 18),
        label: Text(tr('Abrir árvore')),
      );

  /// Cartão de uma fonte (conta do Chess.com ou do Lichess): só leitura.
  Widget _sourceCard(Folder f) {
    final info = SourceInfo.of(f)!;
    final dl = PrepDownloads.instance;
    final ignored = ignoredCount(f);
    return Panel(
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.bolt, size: 18, color: AppColors.accent),
            const SizedBox(width: 6),
            Expanded(
              child: GestureDetector(
                onTap: () {
                  // toque copia o usuário (ou o ID FIDE, no presencial)
                  Clipboard.setData(ClipboardData(text: info.user));
                  toast(context, tr(info.isOtb ? 'ID FIDE ${info.user} copiado.' : 'Usuário ${info.user} copiado.'),
                      important: true);
                },
                child: Text(
                  tr(info.isOtb
                      ? 'PRESENCIAL · ${folderMeta(f)['name'] ?? 'FIDE ${info.user}'}'
                      : '${info.label.toUpperCase()} · ${info.user}'),
                  style: sectionLabelStyle.copyWith(color: AppColors.textStrong)),
              ),
            ),
          ]),
          const SizedBox(height: 4),
          Text(tr('Conta sincronizada: as partidas vêm do site e esta pasta é só leitura. '
              'Para estudar uma linha, use "Copiar para outra pasta" (ex.: Prep).'),
              style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          InkWell(
            onTap: () async {
              if (await editSourceFilter(context, f)) setState(() {});
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                const Icon(Icons.filter_list, size: 16, color: AppColors.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(tr('Filtro: ${sourceFilter(f).summary(withColor: true)}'),
                      style: const TextStyle(fontSize: 12.5, color: AppColors.accent)),
                ),
              ]),
            ),
          ),
          if (info.isOtb) _otbSummary(f),
          if (sourceFilterChanged(f))
            Text(tr('O filtro mudou desde o último download — toque em Atualizar para trazer o restante.'),
                style: TextStyle(fontSize: 12, color: AppColors.analysis)),
          if (ignored > 0)
            Row(children: [
              Expanded(
                child: Text(tr('$ignored partida(s) apagada(s) ficam de fora ao atualizar.'),
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
              ),
              TextButton(
                onPressed: () async {
                  if (!await confirm(context, 'Restaurar as ignoradas?',
                      'Elas voltam no próximo Atualizar.')) {
                    return;
                  }
                  await restoreIgnored(f);
                  _load();
                },
                child: Text(tr('Restaurar')),
              ),
            ]),
          _downloadStatus(f),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            ListenableBuilder(
              listenable: dl,
              builder: (context, _) => _syncButton(f, false, 'Atualizar'),
            ),
            if (info.isOtb) ...[
              OutlinedButton.icon(
                onPressed: () async {
                  if (await manageOtbTours(context, f)) {
                    _load();
                    if (otbTours(f).isNotEmpty) dl.start(f);
                  }
                },
                icon: const Icon(Icons.cell_tower, size: 18),
                label: Text(tr('Torneios (${otbFound(f).length + otbTours(f).length})')),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  if (await importOtbFlow(context, f)) _load();
                },
                icon: const Icon(Icons.upload_file, size: 18),
                label: Text(tr('Importar PGN')),
              ),
            ] else
              ListenableBuilder(
                listenable: dl,
                builder: (context, _) => OutlinedButton.icon(
                  onPressed: dl.isRunning(f.id!)
                      ? null
                      : () async {
                          if (await changeUserFlow(context, f)) _load();
                        },
                  icon: const Icon(Icons.manage_accounts_outlined, size: 18),
                  label: Text(tr('Trocar usuário')),
                ),
              ),
            _treeButton(f),
          ]),
        ],
      ),
    );
  }

  /// Resumo da busca automática presencial (Lichess e chess-results).
  Widget _otbSummary(Folder f) {
    final found = otbFound(f);
    final m = folderMeta(f);
    final errs = Map<String, dynamic>.from((m['auto_errors'] as Map?) ?? const {});
    final li = found.where((t) => t.source == 'lichess' && !t.isOnline).toList();
    final cr = found.where((t) => t.source == 'chess-results' && !t.isJunk).toList();
    final pending = cr.where((t) => t.status.isEmpty).length;
    String games(List<FoundTour> l) => '${l.fold<int>(0, (n, t) => n + t.games)} partidas';
    final at = m['auto_at'] is num ? DateTime.fromMillisecondsSinceEpoch((m['auto_at'] as num).toInt()) : null;
    final lines = <String>[
      if (at == null) 'Busca automática: toque em Atualizar para procurar no Lichess e no chess-results.',
      if (at != null) ...[
        errs['lichess'] != null ? 'Lichess: não deu para procurar (${errs['lichess']})' : 'Lichess: ${li.length} torneios transmitidos · ${games(li)}',
        errs['chess-results'] != null
            ? 'Chess-results: não deu para procurar (${errs['chess-results']})'
            : 'Chess-results: ${cr.length} torneios · ${cr.where((t) => t.games > 0).length} com partidas · ${games(cr)}'
                '${pending > 0 ? ' · $pending a conferir' : ''}',
        'Última busca: ${at.day.toString().padLeft(2, '0')}/${at.month.toString().padLeft(2, '0')} '
            '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
      ],
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.only(top: 2, right: 6),
          child: Icon(Icons.travel_explore, size: 16, color: AppColors.accent),
        ),
        Expanded(child: Text(tr(lines.join('\n')), style: const TextStyle(fontSize: 12))),
      ]),
    );
  }

  Widget _viewTile(Folder f, String color, int count, int all) => InkWell(
        onTap: () => _openFolder(f, colorView: color),
        child: Container(
          height: 52,
          padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.divider))),
          child: Row(children: [
            ColorSwatchBox(white: color == 'white', size: 18),
            const SizedBox(width: 16),
            Expanded(
              child: Text(tr(color == 'white' ? 'Brancas' : 'Pretas'),
                  style: const TextStyle(fontSize: 15, color: AppColors.textStrong)),
            ),
            Text(tr(count == all ? '$count' : '$count de $all'), style: const TextStyle(color: AppColors.textMuted)),
            const Icon(Icons.chevron_right, color: AppColors.textMuted),
          ]),
        ),
      );

  Widget _viewNote() => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Text(tr('Partidas em que ele jogou com esta cor (pela cor gravada em cada partida).'),
            style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
      );

  DownloadState? _lastDone;

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(4)),
        child: Text(tr(text), style: const TextStyle(fontSize: 12, color: AppColors.textStrong)),
      );
}
