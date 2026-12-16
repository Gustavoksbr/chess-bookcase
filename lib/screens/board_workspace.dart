import 'dart:async';

import 'package:flutter/material.dart';

import '../db/library_db.dart';
import '../db/models.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'game_screen.dart';
import '../i18n.dart';
import '../prep/prep_filter.dart' show folderFilter;

/// Aba "Tabuleiro": todos os tabuleiros abertos (partidas e rascunhos),
/// com um menu lateral para trocar entre eles.
class BoardWorkspace extends StatefulWidget {
  const BoardWorkspace({super.key});

  static const maxBoards = 10;

  @override
  State<BoardWorkspace> createState() => BoardWorkspaceState();
}

class _BoardInfo {
  _BoardInfo(this.title, this.subtitle, this.color, {this.isTree = false});
  final String title;
  final String subtitle;
  final Color color;
  final bool isTree;
}

/// Pasta da árvore de um tabuleiro aberto ('tree:ID'), ou nulo.
int? treeFolderOf(OpenBoard b) => b.mode.startsWith('tree:') ? int.tryParse(b.mode.substring(5)) : null;

class BoardWorkspaceState extends State<BoardWorkspace> implements BoardHost {
  final _db = LibraryDb.instance;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _ready = Completer<void>();
  List<OpenBoard> _boards = [];
  OpenBoard? _active;
  int _version = 0;
  final Map<int, _BoardInfo> _info = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _boards = await _db.openBoards();
    if (_boards.isEmpty) {
      final b = OpenBoard(mode: 'edit');
      await _db.insertBoard(b);
      _boards = [b];
    }
    _active = _boards.first;
    await _refreshInfo();
    if (mounted) setState(() {});
    if (!_ready.isCompleted) _ready.complete();
  }

  Future<void> _refreshInfo() async {
    var draftNo = 0;
    final drafts = _boards.where((b) => b.isDraft && treeFolderOf(b) == null).toList()..sort((a, b) => a.id!.compareTo(b.id!));
    final draftIndex = {for (final d in drafts) d.id: ++draftNo};
    for (final b in _boards) {
      final treeId = treeFolderOf(b);
      if (b.isDraft && treeId != null) {
        // árvore de preparação: tem o nome da pasta (do oponente), não "Rascunho N"
        final f = await _db.folder(treeId);
        final side = f == null ? '' : folderFilter(f).color;
        final sideLabel = switch (side) {
          'white' => 'brancas',
          'black' => 'pretas',
          _ => 'as duas cores',
        };
        _info[b.id!] = _BoardInfo(
          f?.name ?? tr('Árvore'),
          tr('Árvore · $sideLabel'),
          f == null ? AppColors.accent : AppColors.folderColors[f.color % AppColors.folderColors.length],
          isTree: true,
        );
      } else if (b.isDraft) {
        final empty = b.movetext.trim().isEmpty || b.movetext.trim() == '*';
        _info[b.id!] = _BoardInfo(
          'Rascunho ${draftIndex[b.id]}',
          empty ? 'Vazio · não salvo' : 'Não salvo na biblioteca',
          AppColors.textMuted,
        );
      } else {
        final g = await _db.game(b.gameId!);
        if (g == null) continue;
        final path = await _db.folderPath(g.folderId);
        final folder = path.isEmpty ? null : path.last;
        final color = folder == null
            ? AppColors.textMuted
            : AppColors.folderColors[folder.color % AppColors.folderColors.length];
        final pending = b.movetext.isNotEmpty ? ' · análise não salva' : '';
        _info[b.id!] = _BoardInfo(
          g.title,
          '${folder?.name ?? 'Biblioteca'}${g.round.isNotEmpty ? ' · R${g.round}' : ''}$pending',
          color,
        );
      }
    }
  }

  // ------------------------------------------------------------ BoardHost

  @override
  int get openBoardCount => _boards.length;

  @override
  void openDrawer() => _scaffoldKey.currentState?.openDrawer();

  @override
  void saveBoard(OpenBoard board) {
    // ignora gravações de tabuleiros que já foram fechados ou trocados
    if (!_boards.any((b) => identical(b, board))) return;
    _db.updateBoard(board);
  }

  @override
  Future<void> showGame(OpenBoard board, int gameId, {GameMode mode = GameMode.analysis}) async {
    final i = _boards.indexWhere((b) => identical(b, board));
    if (i < 0) return;
    final replacement = OpenBoard(
      id: board.id,
      gameId: gameId,
      mode: mode == GameMode.edit ? 'edit' : 'analysis',
      siblingIds: board.siblingIds,
    );
    setState(() {
      _boards[i] = replacement;
      _active = replacement;
      _version++;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _db.updateBoard(replacement));
    await _refreshInfo();
    if (mounted) setState(() {});
  }

  @override
  Future<void> closeBoard(OpenBoard board) async {
    _boards.removeWhere((b) => identical(b, board));
    if (board.id != null) await _db.deleteBoard(board.id!);
    if (_boards.isEmpty) {
      final b = OpenBoard(mode: 'edit');
      await _db.insertBoard(b);
      _boards = [b];
    }
    if (identical(_active, board) || !_boards.contains(_active)) {
      _active = _boards.first;
      _version++;
    }
    await _refreshInfo();
    if (mounted) setState(() {});
  }

  // --------------------------------------------------------------- ações

  /// Abre uma partida (ou volta para ela se já estiver aberta).
  Future<void> openGame(int gameId, {List<int> siblings = const [], GameMode mode = GameMode.analysis}) async {
    await _ready.future;
    var board = _boards.where((b) => b.gameId == gameId).firstOrNull;
    if (board == null) {
      board = OpenBoard(gameId: gameId, mode: mode == GameMode.edit ? 'edit' : 'analysis', siblingIds: siblings);
      await _db.insertBoard(board);
      _boards.insert(0, board);
    } else {
      board.openedAt = DateTime.now().millisecondsSinceEpoch;
      if (siblings.isNotEmpty) board.siblingIds = siblings;
      await _db.updateBoard(board);
    }
    await _activate(board);
    await _trim();
  }

  Future<void> newDraft({String movetext = '', String startFen = '', String mode = 'edit'}) async {
    await _ready.future;
    final b = OpenBoard(mode: mode, movetext: movetext, startFen: startFen);
    await _db.insertBoard(b);
    _boards.insert(0, b);
    await _activate(b);
    await _trim();
  }

  Future<void> _activate(OpenBoard b) async {
    if (!identical(_active, b)) {
      b.openedAt = DateTime.now().millisecondsSinceEpoch;
      _db.updateBoard(b);
    }
    await _refreshInfo();
    if (!mounted) return;
    setState(() {
      _active = b;
      _version++;
    });
  }

  /// Mantém no máximo [BoardWorkspace.maxBoards]; nunca descarta rascunhos com lances
  /// nem análises não salvas.
  Future<void> _trim() async {
    if (_boards.length <= BoardWorkspace.maxBoards) return;
    final candidates = _boards
        .where((b) => !identical(b, _active))
        .where((b) => b.isDraft ? (b.movetext.trim().isEmpty || b.movetext.trim() == '*') : b.movetext.isEmpty)
        .toList()
      ..sort((a, b) => a.openedAt.compareTo(b.openedAt));
    for (final b in candidates) {
      if (_boards.length <= BoardWorkspace.maxBoards) break;
      _boards.remove(b);
      await _db.deleteBoard(b.id!);
    }
    if (mounted) setState(() {});
  }

  Future<void> _close(OpenBoard b) async {
    final hasContent = AppSettings.instance.confirmDiscard &&
        (b.isDraft ? !(b.movetext.trim().isEmpty || b.movetext.trim() == '*') : b.movetext.isNotEmpty);
    if (hasContent) {
      final ok = await confirm(
        context,
        b.isDraft ? 'Descartar rascunho?' : 'Fechar sem salvar a análise?',
        b.isDraft
            ? 'Este rascunho não está na biblioteca e será perdido.'
            : 'A análise feita no modo Analisar será descartada. A partida salva não muda.',
        action: 'Descartar',
      );
      if (!ok) return;
    }
    await closeBoard(b);
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final active = _active;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      key: _scaffoldKey,
      drawer: _drawer(),
      onDrawerChanged: (open) {
        if (open) _refreshInfo().then((_) => mounted ? setState(() {}) : null);
      },
      body: active == null
          ? const Center(child: CircularProgressIndicator())
          : GameScreen(
              key: ValueKey('board-${active.id}-$_version'),
              board: active,
              host: this,
            ),
    );
  }

  Widget _drawer() {
    final sorted = [..._boards]..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    final trees = sorted.where((b) => treeFolderOf(b) != null).toList();
    final others = sorted.where((b) => treeFolderOf(b) == null).toList();
    return Drawer(
      backgroundColor: AppColors.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(tr('Tabuleiros abertos'),
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  newDraft();
                },
                icon: const Icon(Icons.add),
                label: Text(tr('Novo tabuleiro (rascunho)')),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  if (trees.isNotEmpty) ...[
                    _section('Árvores'),
                    for (final b in trees) _tile(b),
                    if (others.isNotEmpty) _section('Partidas e rascunhos'),
                  ],
                  for (final b in others) _tile(b),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                tr('Rascunhos ficam guardados no celular, mas fora da biblioteca até você salvar.'),
                style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(OpenBoard b) {
    final info = _info[b.id];
    final active = identical(b, _active);
    final isTree = info?.isTree ?? treeFolderOf(b) != null;
    final color = info?.color ?? AppColors.textMuted;
    return Material(
      color: active ? AppColors.accent.withValues(alpha: 0.15) : Colors.transparent,
      child: ListTile(
        leading: isTree
            // árvore: ícone próprio num círculo com a cor da pasta, para não parecer um rascunho
            ? CircleAvatar(
                radius: 18,
                backgroundColor: color.withValues(alpha: 0.22),
                child: Icon(Icons.account_tree, size: 20, color: color),
              )
            : SizedBox(
                width: 36,
                child: Icon(b.isDraft ? Icons.edit_note : Icons.grid_on, color: color),
              ),
        title: Text(isTree ? (info?.title ?? '…') : tr(info?.title ?? '…'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: AppColors.textStrong, fontWeight: active ? FontWeight.w700 : FontWeight.w500, fontSize: 14.5)),
        subtitle: Text(isTree ? (info?.subtitle ?? '') : tr(info?.subtitle ?? ''),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: isTree ? color : null)),
        trailing: IconButton(
          tooltip: tr('Fechar'),
          icon: const Icon(Icons.close, size: 20),
          onPressed: () => _close(b),
        ),
        onTap: () {
          Navigator.of(context).pop();
          _activate(b);
        },
      ),
    );
  }

  /// Título de uma seção do menu ("Árvores", "Partidas e rascunhos").
  Widget _section(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Text(tr(text).toUpperCase(),
            style: const TextStyle(
                fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w600, color: AppColors.textMuted)),
      );
}
