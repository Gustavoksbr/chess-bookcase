import 'dart:async';

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess/move_tree.dart';
import '../chess/openings.dart';
import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../engine/engine.dart';
import '../library_actions.dart';
import '../main.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/explorer_panel.dart';
import '../widgets/move_list.dart';
import 'engine_settings_screen.dart';
import 'game_info_screen.dart';

enum GameMode { edit, analysis }

/// Tela da partida, com os modos Editar (salva sozinho) e Analisar (rascunho).
///
/// Com [gameId] nulo funciona como tabuleiro livre.
class GameScreen extends StatefulWidget {
  const GameScreen({
    super.key,
    required this.gameId,
    this.siblingIds,
    this.initialMode = GameMode.edit,
    this.engineOn,
    this.embedded = false,
  });

  /// Aberto como aba (tabuleiro livre), sem botão de voltar.
  final bool embedded;
  final int? gameId;
  final List<int>? siblingIds;
  final GameMode initialMode;

  /// Mantém o motor ligado/desligado ao pular para outra partida.
  final bool? engineOn;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  final _db = LibraryDb.instance;
  final _engine = EngineController.instance;
  final _settings = AppSettings.instance;
  final _currentKey = GlobalKey();
  final _movesScroll = ScrollController();

  GameRecord? _record;
  late MoveTree _tree;
  late MoveNode _current;
  ChessboardController? _board;
  late GameMode _mode;
  Side _orientation = Side.white;
  bool _loading = true;
  bool _engineOn = false;
  bool _explorerOn = false;

  // salvamento automático (modo Editar)
  Timer? _saveTimer;
  Timer? _pathTimer;
  bool _saving = false;
  bool _dirty = false;

  // rascunho (modo Analisar)
  String _snapshot = '';
  List<int> _snapshotPath = [];
  bool _draftDirty = false;

  String? _autoOpening;
  List<GameRecord> _siblings = [];

  bool get _isFreeBoard => widget.gameId == null;
  bool get _analysis => _mode == GameMode.analysis || _isFreeBoard;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _engine.addListener(_onEngine);
    _settings.addListener(_onSettings);
    _load();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _pathTimer?.cancel();
    if (_dirty) _saveNow();
    _savePath();
    _engine.removeListener(_onEngine);
    _settings.removeListener(_onSettings);
    _engine.stop(owner: this);
    _board?.dispose();
    _movesScroll.dispose();
    super.dispose();
  }

  void _onEngine() {
    if (mounted) setState(() {});
  }

  void _onSettings() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    GameRecord? rec;
    if (widget.gameId != null) {
      rec = await _db.game(widget.gameId!);
      if (rec == null) {
        if (mounted) Navigator.of(context).pop();
        return;
      }
      rec.openedAt = DateTime.now().millisecondsSinceEpoch;
      await _db.markOpened(rec.id!);
    }
    MoveTree tree;
    try {
      tree = rec == null ? MoveTree.fromFen(null) : MoveTree.fromPgn(rec.movetext, fen: rec.startFen);
    } catch (_) {
      tree = MoveTree.fromFen(null);
    }
    final siblings = <GameRecord>[];
    if (rec != null) {
      final ids = widget.siblingIds;
      if (ids != null && ids.contains(rec.id)) {
        for (final id in ids) {
          final g = await _db.game(id);
          if (g != null) siblings.add(g);
        }
      } else {
        siblings.addAll(await _db.games(rec.folderId, sort: _settings.folderSort));
      }
    }
    if (!mounted) return;
    _record = rec;
    _tree = tree;
    _current = rec == null ? tree.root : tree.nodeAt(MoveTree.parsePath(rec.lastPath));
    _orientation = rec?.mySide == 'black' ? Side.black : Side.white;
    _autoOpening = Openings.instance.lookup(tree.mainline)?.name;
    _siblings = siblings;
    _board = ChessboardController(game: _gameData());
    if (_analysis) _enterAnalysisSnapshot();
    _engineOn = _settings.engineEnabled && (widget.engineOn ?? _settings.engineOnOpen);
    setState(() => _loading = false);
    if (_engineOn) _startEngine();
    _scrollToCurrent();
  }

  // ------------------------------------------------------------ tabuleiro

  GameData _gameData() {
    final pos = _current.position;
    return GameData(
      fen: pos.fen,
      lastMove: _current.move,
      playerSide: PlayerSide.both,
      sideToMove: pos.turn,
      kingSquareInCheck: pos.isCheck ? pos.board.kingOf(pos.turn) : null,
      validMoves: makeLegalMoves(pos),
    );
  }

  void _goTo(MoveNode node, {bool animate = true}) {
    if (identical(node, _current)) return;
    setState(() => _current = node);
    _board?.updatePosition(_gameData(), animate: animate, resetPremove: true);
    if (_engineOn) _engine.analyze(node.position, owner: this);
    _schedulePathSave();
    _scrollToCurrent();
  }

  void _onMove(Move move, {bool? viaDragAndDrop}) {
    final before = _current.children.length;
    final node = _tree.play(_current, move, draft: _analysis && !_isFreeBoard);
    final created = _current.children.length != before;
    setState(() => _current = node);
    _board?.updatePosition(_gameData(), animate: viaDragAndDrop != true);
    if (_engineOn) _engine.analyze(node.position, owner: this);
    if (created) {
      _changed();
      if (!node.isMainContinuation) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            duration: const Duration(milliseconds: 1500),
            content: Text(_isFreeBoard || _mode == GameMode.analysis
                ? 'Nova variante (rascunho)'
                : 'Nova variante salva na partida'),
          ));
      }
    }
    _schedulePathSave();
    _scrollToCurrent();
  }

  void _scrollToCurrent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _currentKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, alignment: 0.5, duration: const Duration(milliseconds: 150));
      } else if (_current.isRoot && _movesScroll.hasClients) {
        _movesScroll.jumpTo(0);
      }
    });
  }

  void _prev() {
    final p = _current.parent;
    if (p != null) _goTo(p);
  }

  void _next() {
    final c = _current.mainChild;
    if (c != null) _goTo(c);
  }

  void _first() => _goTo(_tree.root, animate: false);

  void _last() {
    var n = _current;
    while (n.mainChild != null) {
      n = n.mainChild!;
    }
    _goTo(n, animate: false);
  }

  // ------------------------------------------------------------- salvar

  /// Chamado sempre que a árvore muda.
  void _changed() {
    if (_isFreeBoard) {
      setState(() {});
      return;
    }
    if (_mode == GameMode.analysis) {
      setState(() => _draftDirty = true);
      return;
    }
    _dirty = true;
    setState(() {});
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), _saveNow);
  }

  Future<void> _saveNow() async {
    final rec = _record;
    if (rec == null || !_dirty) return;
    _dirty = false;
    _saving = true;
    if (mounted) setState(() {});
    _applyTreeToRecord(rec);
    await _db.updateGame(rec);
    _saving = false;
    if (mounted) setState(() {});
  }

  void _applyTreeToRecord(GameRecord rec) {
    rec.movetext = _tree.toMovetext();
    final main = _tree.mainline;
    rec.plyCount = main.length;
    rec.lastPath = MoveTree.formatPath(_current.path);
    final op = Openings.instance.lookup(main);
    if (rec.opening.isEmpty || rec.opening == _autoOpening) {
      rec.opening = op?.name ?? '';
      rec.eco = op?.eco ?? '';
      _autoOpening = op?.name;
    }
    if (main.isNotEmpty && (rec.result == '*' || rec.result.isEmpty)) {
      final r = resultFromPosition(main.last.position);
      if (r != null) {
        rec.result = r;
        if (main.last.position.isCheckmate) rec.termination = 'Xeque-mate';
        if (main.last.position.isStalemate) rec.termination = 'Afogamento';
      }
    }
  }

  void _schedulePathSave() {
    _pathTimer?.cancel();
    _pathTimer = Timer(const Duration(seconds: 1), _savePath);
  }

  void _savePath() {
    final rec = _record;
    if (rec == null || _mode == GameMode.analysis) return;
    final path = MoveTree.formatPath(_current.path);
    if (path == rec.lastPath) return;
    rec.lastPath = path;
    _db.updateGame(rec, touch: false);
  }

  // ------------------------------------------------------------- modos

  void _enterAnalysisSnapshot() {
    _snapshot = _tree.toMovetext();
    _snapshotPath = _current.path;
    _draftDirty = false;
  }

  Future<void> _setMode(GameMode m) async {
    if (m == _mode) return;
    if (m == GameMode.analysis) {
      await _saveNow();
      setState(() {
        _mode = GameMode.analysis;
        _enterAnalysisSnapshot();
      });
      return;
    }
    // voltando para Editar
    if (_draftDirty) {
      final choice = await _askDraft();
      if (choice == null) return;
      if (choice == 'save') {
        _saveDraft(stayInAnalysis: false);
      } else {
        _discardDraft();
      }
    }
    setState(() => _mode = GameMode.edit);
  }

  Future<String?> _askDraft() => showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Análise não salva'),
          content: const Text('Você fez alterações no modo Analisar. O que fazer com elas?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'discard'),
              child: const Text('Descartar', style: TextStyle(color: AppColors.loss)),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Salvar na partida')),
          ],
        ),
      );

  void _saveDraft({bool stayInAnalysis = true}) {
    _tree.clearDraft();
    _dirty = true;
    _saveNow();
    setState(() {
      if (stayInAnalysis) {
        _enterAnalysisSnapshot();
      } else {
        _draftDirty = false;
      }
    });
    toast(context, 'Análise salva na partida.');
  }

  void _discardDraft() {
    final tree = MoveTree.fromPgn(_snapshot, fen: _record?.startFen);
    _tree = tree;
    _current = tree.nodeAt(_snapshotPath);
    _draftDirty = false;
    _board?.updatePosition(_gameData(), animate: false, resetPremove: true);
    if (_engineOn) _engine.analyze(_current.position, owner: this);
    setState(() {});
  }

  Future<bool> _confirmLeave() async {
    if (!_draftDirty || _mode != GameMode.analysis) return true;
    final choice = await _askDraft();
    if (choice == null) return false;
    if (choice == 'save') {
      _tree.clearDraft();
      _dirty = true;
      await _saveNow();
    }
    _draftDirty = false;
    return true;
  }

  // -------------------------------------------------------------- motor

  void _startEngine() {
    _engine.analyze(_current.position, owner: this);
    _engine.start();
  }

  void _toggleEngine() {
    if (!_settings.engineEnabled) {
      toast(context, 'O Stockfish está desligado em Ajustes › Motor de análise.');
      return;
    }
    setState(() => _engineOn = !_engineOn);
    if (_engineOn) {
      _startEngine();
    } else {
      _engine.stop(owner: this);
    }
  }

  Future<void> _openEngineSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EngineSettingsScreen()));
    if (!_settings.engineEnabled && _engineOn) {
      setState(() => _engineOn = false);
      _engine.stop(owner: this);
    } else if (_engineOn) {
      _engine.analyze(_current.position, owner: this);
      _engine.start();
    }
  }

  void _playEngineLine(EngineLine line) {
    final m = line.firstMove;
    if (m == null || !identical(line.startPosition, _current.position)) return;
    _onMove(m);
  }

  // ------------------------------------------------------- ações de lance

  Future<void> _moveMenu(MoveNode node) async {
    _goTo(node);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '${node.moveNumber}${node.isWhiteMove ? '.' : '…'} ${node.san}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final nag in const [1, 2, 3, 4, 5, 6])
                      ChoiceChip(
                        label: Text(nagSymbol(nag), style: const TextStyle(fontWeight: FontWeight.w700)),
                        selected: node.nags.contains(nag),
                        onSelected: (_) => Navigator.pop(ctx, 'nag$nag'),
                      ),
                    ActionChip(label: const Text('Limpar'), onPressed: () => Navigator.pop(ctx, 'nag0')),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.call_split, color: AppColors.accent),
                title: const Text('Adicionar variante'),
                subtitle: Text('Volta para antes de ${node.san} para você jogar outro lance'),
                onTap: () => Navigator.pop(ctx, 'variant'),
              ),
              ListTile(
                leading: const Icon(Icons.comment_outlined),
                title: Text(node.comments.isEmpty ? 'Adicionar comentário' : 'Editar comentário'),
                onTap: () => Navigator.pop(ctx, 'comment'),
              ),
              if (!_isMainline(node))
                ListTile(
                  leading: const Icon(Icons.vertical_align_top),
                  title: const Text('Tornar linha principal'),
                  onTap: () => Navigator.pop(ctx, 'main'),
                ),
              if (!_isMainline(node))
                ListTile(
                  leading: const Icon(Icons.arrow_upward),
                  title: const Text('Subir variante'),
                  onTap: () => Navigator.pop(ctx, 'up'),
                ),
              ListTile(
                leading: const Icon(Icons.content_cut, color: AppColors.loss),
                title: const Text('Excluir a partir daqui', style: TextStyle(color: AppColors.loss)),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action.startsWith('nag')) {
      final nag = int.parse(action.substring(3));
      setState(() {
        if (nag == 0) {
          node.nags.clear();
        } else if (node.nags.contains(nag)) {
          node.nags.remove(nag);
        } else {
          node.nags
            ..removeWhere((n) => n >= 1 && n <= 6)
            ..add(nag);
        }
      });
      _changed();
    } else if (action == 'variant') {
      final parent = node.parent;
      if (parent == null) return;
      _goTo(parent);
      toast(
        context,
        _isFreeBoard || _mode == GameMode.analysis
            ? 'Jogue o lance alternativo: ele vira uma variante de ${node.san} (rascunho).'
            : 'Jogue o lance alternativo: ele vira uma variante de ${node.san} e é salvo na partida.',
      );
    } else if (action == 'comment') {
      await _editComment(node);
    } else if (action == 'main') {
      _tree.promoteToMainline(node);
      _changed();
    } else if (action == 'up') {
      _tree.promoteVariation(node);
      _changed();
    } else if (action == 'delete') {
      final parent = _tree.delete(node);
      _goTo(parent, animate: false);
      _changed();
    }
  }

  bool _isMainline(MoveNode node) {
    MoveNode n = node;
    while (n.parent != null) {
      if (!n.isMainContinuation) return false;
      n = n.parent!;
    }
    return true;
  }

  Future<void> _editComment(MoveNode node) async {
    if (node.isRoot) {
      final text = await askText(context,
          title: 'Comentário inicial', initial: _tree.gameComments.join(' '), maxLines: 5);
      if (text == null) return;
      setState(() => _tree.gameComments = text.isEmpty ? [] : [text]);
      _changed();
      return;
    }
    final text = await askText(context,
        title: 'Comentário em ${node.san}', initial: node.comments.map(cleanComment).join(' '), maxLines: 5);
    if (text == null) return;
    // preserva comandos como [%eval] e [%cal]
    final commands = node.comments.expand((c) => RegExp(r'\[%[^\]]*\]').allMatches(c).map((m) => m.group(0)!));
    setState(() {
      node.comments = [
        if (text.isNotEmpty) text,
        if (commands.isNotEmpty) commands.join(' '),
      ];
    });
    _changed();
  }

  // --------------------------------------------------------------- menu

  Future<void> _menu(String action) async {
    final rec = _record;
    switch (action) {
      case 'flip':
        setState(() => _orientation = _orientation.opposite);
      case 'info':
        if (rec == null) return;
        if (_dirty) await _saveNow();
        if (!mounted) return;
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GameInfoScreen(game: rec)));
        setState(() {});
      case 'copy':
        await Clipboard.setData(ClipboardData(text: _currentPgn()));
        if (mounted) toast(context, 'PGN copiado.');
      case 'fen':
        await Clipboard.setData(ClipboardData(text: _current.position.fen));
        if (mounted) toast(context, 'FEN copiado.');
      case 'share':
        if (rec != null) {
          if (_dirty) await _saveNow();
          if (!mounted) return;
          final copy = rec.copy()..movetext = _tree.toMovetext();
          await shareGames(context, [copy], fileName: rec.title);
        }
      case 'move':
        if (rec == null) return;
        final choice = await pickFolder(context, title: 'Mover partida para…');
        if (choice == null) return;
        await _db.moveGame(rec.id!, choice.id);
        rec.folderId = choice.id;
        if (mounted) toast(context, 'Partida movida.');
      case 'delete':
        if (rec == null) return;
        if (await confirm(context, 'Excluir partida?', '${rec.title} será apagada deste celular.')) {
          _dirty = false;
          await _db.deleteGame(rec.id!);
          if (mounted) Navigator.of(context).pop();
        }
      case 'saveFree':
        await _saveFreeBoard();
    }
  }

  String _currentPgn() {
    final rec = _record ?? GameRecord(startFen: _tree.customStart ? _tree.root.position.fen : '');
    final headers = headersFor(rec);
    if (_tree.customStart) {
      headers['SetUp'] = '1';
      headers['FEN'] = _tree.root.position.fen;
    }
    return _tree.toPgnGame(headers).makePgn();
  }

  Future<void> _saveFreeBoard() async {
    final choice = await pickFolder(context, title: 'Salvar na biblioteca em…');
    if (choice == null || !mounted) return;
    final g = await createGame(choice.id, fen: _tree.customStart ? _tree.root.position.fen : '');
    _tree.clearDraft();
    _applyTreeToRecord(g);
    await _db.updateGame(g);
    if (!mounted) return;
    final info = GameInfoScreen(game: g, openGameAfter: true);
    if (widget.embedded) {
      // limpa o tabuleiro livre e abre a partida salva na Biblioteca
      _resetFreeBoard();
      HomeShell.openInLibrary(context, info);
    } else {
      await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => info));
    }
  }

  void _resetFreeBoard() {
    setState(() {
      _tree = MoveTree.fromFen(null);
      _current = _tree.root;
    });
    _board?.updatePosition(_gameData(), animate: false, resetPremove: true);
    if (_engineOn) _engine.analyze(_current.position, owner: this);
  }

  Future<void> _openSibling(int offset) async {
    final rec = _record;
    if (rec == null) return;
    final i = _siblings.indexWhere((g) => g.id == rec.id);
    final j = i + offset;
    if (i < 0 || j < 0 || j >= _siblings.length) return;
    if (!await _confirmLeave()) return;
    if (_dirty) await _saveNow();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(PageRouteBuilder(
      pageBuilder: (_, __, ___) => GameScreen(
        gameId: _siblings[j].id,
        siblingIds: _siblings.map((g) => g.id!).toList(),
        initialMode: _mode,
        engineOn: _engineOn,
      ),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    ));
  }

  // -------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    if (_loading || _board == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
    }
    return PopScope(
      canPop: !(_draftDirty && _mode == GameMode.analysis),
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await _confirmLeave() && mounted) nav.pop();
      },
      child: Scaffold(
        appBar: _appBar(),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (!_isFreeBoard) _modeBar(),
              if (_mode == GameMode.analysis && !_isFreeBoard) _draftBanner(),
              if (_isFreeBoard) _freeBanner(),
              if (_engineOn) _enginePanel(),
              _boardArea(),
              if (_siblings.length > 1) _siblingStrip(),
              Expanded(
                child: _explorerOn
                    ? Column(
                        children: [
                          Expanded(
                            flex: 3,
                            child: ExplorerPanel(position: _current.position, onMove: (m) => _onMove(m)),
                          ),
                          Container(height: 1, color: AppColors.border),
                          Expanded(flex: 2, child: _movesView()),
                        ],
                      )
                    : _movesView(),
              ),
              _bottomBar(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _movesView() {
    return Container(
      width: double.infinity,
      color: AppColors.surface,
      child: SingleChildScrollView(
        controller: _movesScroll,
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
        child: MoveList(
          tree: _tree,
          current: _current,
          currentKey: _currentKey,
          onTap: (n) => _goTo(n),
          onLongPress: _moveMenu,
        ),
      ),
    );
  }

  PreferredSizeWidget _appBar() {
    final rec = _record;
    String subtitle = '';
    if (rec != null) {
      final parts = <String>[
        if (rec.event.isNotEmpty) rec.event,
        if (rec.round.isNotEmpty) 'Rodada ${rec.round}',
        displayResult(rec.result),
      ];
      subtitle = parts.join(' · ');
    }
    return AppBar(
      automaticallyImplyLeading: !widget.embedded,
      titleSpacing: widget.embedded ? 16 : 0,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(rec?.title ?? 'Tabuleiro livre', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16)),
          if (subtitle.isNotEmpty)
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted, fontWeight: FontWeight.w400)),
        ],
      ),
      actions: [
        if (rec != null)
          IconButton(tooltip: 'Informações da partida', icon: const Icon(Icons.info_outline), onPressed: () => _menu('info')),
        PopupMenuButton<String>(
          tooltip: 'Mais opções',
          onSelected: _menu,
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'flip', child: Text('Virar tabuleiro')),
            if (_isFreeBoard) const PopupMenuItem(value: 'saveFree', child: Text('Salvar na biblioteca')),
            const PopupMenuItem(value: 'copy', child: Text('Copiar PGN')),
            const PopupMenuItem(value: 'fen', child: Text('Copiar FEN da posição')),
            if (rec != null) const PopupMenuItem(value: 'share', child: Text('Exportar PGN')),
            if (rec != null) const PopupMenuItem(value: 'move', child: Text('Mover para outra pasta')),
            if (rec != null) const PopupMenuItem(value: 'delete', child: Text('Excluir partida')),
          ],
        ),
      ],
    );
  }

  Widget _modeBar() {
    final edit = _mode == GameMode.edit;
    Widget seg(GameMode m, IconData icon, String label, Color color, Color fg) {
      final active = _mode == m;
      return Material(
        color: active ? color : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => _setMode(m),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: active ? fg : AppColors.text),
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700, color: active ? fg : AppColors.text)),
              ],
            ),
          ),
        ),
      );
    }

    String status;
    Color statusColor;
    if (edit) {
      status = _saving || _dirty ? 'Salvando…' : 'Salvo automaticamente';
      statusColor = AppColors.good;
    } else {
      final n = _countDraft();
      status = _draftDirty ? (n > 0 ? '$n lance${n == 1 ? '' : 's'} novo${n == 1 ? '' : 's'}' : 'Alterado') : 'Nada alterado';
      statusColor = AppColors.analysis;
    }

    return Container(
      height: 48,
      color: AppColors.strip,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(6)),
            child: Row(children: [
              seg(GameMode.edit, Icons.edit_outlined, 'Editar', AppColors.good, Colors.white),
              seg(GameMode.analysis, Icons.search, 'Analisar', AppColors.analysis, AppColors.background),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (edit && !_saving && !_dirty) Icon(Icons.check, size: 15, color: statusColor),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(status,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: statusColor)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  int _countDraft() {
    int walk(MoveNode n) => (n.draft ? 1 : 0) + n.children.fold(0, (s, c) => s + walk(c));
    return walk(_tree.root);
  }

  Widget _draftBanner() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      decoration: const BoxDecoration(
        color: AppColors.analysisBg,
        border: Border.symmetric(horizontal: BorderSide(color: AppColors.analysisBorder)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 18, color: Color(0xFFE8A33A)),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Rascunho: nada aqui altera a partida salva.',
                style: TextStyle(fontSize: 12, color: Color(0xFFF0D6A8))),
          ),
          if (_draftDirty) ...[
            TextButton(
              onPressed: _discardDraft,
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFF0D6A8), visualDensity: VisualDensity.compact),
              child: const Text('Descartar', style: TextStyle(fontSize: 12)),
            ),
            OutlinedButton(
              onPressed: () => _saveDraft(),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.analysisLight,
                side: const BorderSide(color: Color(0xFFE8A33A)),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('Salvar', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _freeBanner() {
    return Container(
      height: 44,
      color: AppColors.strip,
      padding: const EdgeInsets.only(left: 12, right: 4),
      child: Row(
        children: [
          const Expanded(
            child: Text('Tabuleiro livre — nada é salvo até você pedir.',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ),
          TextButton.icon(
            onPressed: _saveFreeBoard,
            icon: const Icon(Icons.save_alt, size: 18),
            label: const Text('Salvar na biblioteca'),
          ),
        ],
      ),
    );
  }

  Widget _enginePanel() {
    final best = _engine.best;
    final eval = best?.evalText ?? (_current.position.isGameOver ? '—' : '…');
    final status = _engine.error != null
        ? _engine.error!
        : _engine.isStarting
            ? 'Iniciando ${_engine.engineName}…'
            : _current.position.isGameOver
                ? 'Fim de jogo'
                : '${_engine.engineName} · prof. ${_engine.depth}/${_settings.infinite ? '∞' : kDepthLimit}'
                    '${_engine.nps > 0 ? ' · ${(_engine.nps / 1000).round()} kn/s' : ''}';
    final compact = _mode == GameMode.edit && !_isFreeBoard;
    final lines = compact ? _engine.lines.take(1) : _engine.lines;
    return Container(
      color: AppColors.surface,
      child: Column(
        children: [
          InkWell(
            onTap: _openEngineSettings,
            child: SizedBox(
              height: 36,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 58,
                    child: Text(eval,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textStrong)),
                  ),
                  Expanded(
                    child: Text(status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12, color: _engine.error != null ? AppColors.loss : AppColors.textMuted)),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: Icon(Icons.tune, size: 18, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ),
          for (final l in lines)
            InkWell(
              onTap: () => _playEngineLine(l),
              child: Container(
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFF2F2D2B)))),
                child: Row(
                  children: [
                    SizedBox(
                      width: 50,
                      child: Text(l.evalText,
                          style: const TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textStrong)),
                    ),
                    Expanded(
                      child: Text(l.pvText(),
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _boardArea() {
    return LayoutBuilder(builder: (context, constraints) {
      final showBar = _engineOn && _settings.showEvalBar;
      final width = constraints.maxWidth - (showBar ? 10 : 0);
      final best = _engine.best;
      final shapes = <Shape>{};
      if (_engineOn && _settings.showArrow && best != null && identical(best.startPosition, _current.position)) {
        final m = best.firstMove;
        if (m is NormalMove) {
          shapes.add(Arrow(color: const Color(0xAA15781B), orig: m.from, dest: m.to));
        }
      }
      final board = Chessboard(
        size: width,
        controller: _board!,
        orientation: _orientation,
        onMove: _onMove,
        shapes: shapes,
        settings: ChessboardSettings(
          colorScheme: _settings.boardTheme,
          pieceAssets: _settings.pieceSet.assets,
          enableCoordinates: _settings.showCoordinates,
          enablePremoves: false,
        ),
      );
      if (!showBar) return board;
      final v = best?.barValue ?? 0;
      final whiteShare = (v + 1) / 2;
      final whiteOnBottom = _orientation == Side.white;
      return Row(
        children: [
          SizedBox(
            width: 10,
            height: width,
            child: Column(
              children: [
                Expanded(
                  flex: ((whiteOnBottom ? 1 - whiteShare : whiteShare) * 1000).round().clamp(1, 999),
                  child: Container(color: whiteOnBottom ? const Color(0xFF333333) : const Color(0xFFEEEEEE)),
                ),
                Expanded(
                  flex: ((whiteOnBottom ? whiteShare : 1 - whiteShare) * 1000).round().clamp(1, 999),
                  child: Container(color: whiteOnBottom ? const Color(0xFFEEEEEE) : const Color(0xFF333333)),
                ),
              ],
            ),
          ),
          board,
        ],
      );
    });
  }

  Widget _siblingStrip() {
    final rec = _record!;
    final i = _siblings.indexWhere((g) => g.id == rec.id);
    String label(GameRecord g) {
      final opp = g.mySide == 'white'
          ? g.blackLabel
          : g.mySide == 'black'
              ? g.whiteLabel
              : g.title;
      return g.round.isNotEmpty ? 'R${g.round} · $opp' : opp;
    }

    final prev = i > 0 ? _siblings[i - 1] : null;
    final next = i >= 0 && i < _siblings.length - 1 ? _siblings[i + 1] : null;
    return Container(
      height: 36,
      color: AppColors.strip,
      child: Row(
        children: [
          Expanded(
            child: prev == null
                ? const SizedBox()
                : InkWell(
                    onTap: () => _openSibling(-1),
                    child: Row(children: [
                      const Icon(Icons.chevron_left, size: 18, color: AppColors.textMuted),
                      Flexible(
                        child: Text(label(prev),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                      ),
                    ]),
                  ),
          ),
          Text(i >= 0 ? '${i + 1} de ${_siblings.length}' : '',
              style: const TextStyle(fontSize: 12, color: AppColors.textFaint)),
          Expanded(
            child: next == null
                ? const SizedBox()
                : InkWell(
                    onTap: () => _openSibling(1),
                    child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Flexible(
                        child: Text(label(next),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                      ),
                      const Icon(Icons.chevron_right, size: 18, color: AppColors.textMuted),
                    ]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _bottomBar() {
    Widget btn(IconData icon, String tip, VoidCallback? onTap, {Color? color}) => Expanded(
          child: IconButton(
            tooltip: tip,
            onPressed: onTap,
            icon: Icon(icon, color: color ?? AppColors.text),
          ),
        );
    return Container(
      height: 52,
      decoration: const BoxDecoration(
        color: AppColors.strip,
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: Row(
        children: [
          btn(Icons.memory, _engineOn ? 'Desligar Stockfish' : 'Ligar Stockfish', _toggleEngine,
              color: _engineOn ? AppColors.accent : null),
          btn(Icons.menu_book_outlined, _explorerOn ? 'Fechar explorador' : 'Explorador (mestres e tablebase)',
              () => setState(() => _explorerOn = !_explorerOn),
              color: _explorerOn ? AppColors.accent : null),
          btn(Icons.swap_vert, 'Virar tabuleiro', () => _menu('flip')),
          btn(Icons.first_page, 'Início', _current.isRoot ? null : _first),
          btn(Icons.chevron_left, 'Lance anterior', _current.isRoot ? null : _prev),
          btn(Icons.chevron_right, 'Próximo lance', _current.mainChild == null ? null : _next),
          btn(Icons.last_page, 'Fim', _current.mainChild == null ? null : _last),
        ],
      ),
    );
  }
}
