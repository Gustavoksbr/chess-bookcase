import 'dart:async';
import 'dart:math' as math;

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../chess/game_link.dart';
import '../chess/move_tree.dart';
import '../chess/openings.dart';
import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../engine/engine.dart';
import '../library_actions.dart';
import '../lichess_export.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/explorer_panel.dart';
import '../widgets/move_list.dart';
import '../widgets/player_bar.dart';
import '../main.dart';
import '../prep/opponents.dart' show deleteGameRemembering;
import 'board_editor_screen.dart';
import 'engine_settings_screen.dart';
import 'game_info_screen.dart';
import '../i18n.dart';
import '../widgets/site_icon.dart';

enum GameMode { edit, analysis }

/// Quem hospeda o tabuleiro (a aba Tabuleiro, com a lista de tabuleiros abertos).
abstract class BoardHost {
  void openDrawer();
  int get openBoardCount;

  /// Troca a partida mostrada neste tabuleiro (partida seguinte da pasta,
  /// ou um rascunho que acabou de ser salvo na biblioteca).
  Future<void> showGame(OpenBoard board, int gameId, {GameMode mode = GameMode.analysis});

  /// Grava o estado do tabuleiro (rascunho, lance atual, modo).
  void saveBoard(OpenBoard board);

  Future<void> closeBoard(OpenBoard board);
}

/// Tela de um tabuleiro: uma partida salva (modos Editar e Analisar) ou um rascunho.
class GameScreen extends StatefulWidget {
  const GameScreen({super.key, required this.board, required this.host});
  final OpenBoard board;
  final BoardHost host;

  /// O motor fica ligado/desligado ao trocar de tabuleiro.
  static bool? engineOnSession;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  final _db = LibraryDb.instance;
  final _engine = EngineController.instance;
  final _settings = AppSettings.instance;
  final _currentKey = GlobalKey();
  final _movesScroll = ScrollController();

  OpenBoard get _ob => widget.board;

  GameRecord? _record;
  late MoveTree _tree;
  late MoveNode _current;
  ChessboardController? _board;
  late GameMode _mode;
  Side _orientation = Side.white;
  bool _loading = true;
  bool _engineOn = false;
  bool _engineExpanded = false;
  bool _explorerOn = false;
  double? _boardFraction;

  /// Tamanho guardado do tabuleiro: um com o explorador aberto, outro fechado.
  double get _savedFraction => _explorerOn ? _settings.boardFractionExplorer : _settings.boardFraction;
  set _savedFraction(double v) {
    if (_explorerOn) {
      _settings.boardFractionExplorer = v;
    } else {
      _settings.boardFraction = v;
    }
  }

  // salvamento automático (modo Editar)
  Timer? _saveTimer;
  Timer? _boardTimer;
  bool _saving = false;
  bool _dirty = false;

  // rascunho (modo Analisar)
  String _snapshot = '';
  List<int> _snapshotPath = [];
  bool _draftDirty = false;

  String? _autoOpening;
  List<GameRecord> _siblings = [];

  /// Tabuleiro de árvore (aberto pelo "Abrir árvore" de uma pasta): o explorador mostra
  /// a árvore dessa pasta e a lista de lances mostra só a linha que você está jogando.
  int? get _treeFolderId => _ob.mode.startsWith('tree:') ? int.tryParse(_ob.mode.substring(5)) : null;

  /// Partida baixada do Chess.com/Lichess: guarda o jogo real, não se edita.
  bool _readOnly = false;
  String _folderLabel = '';
  String _treeName = ''; // nome da pasta da árvore (tabuleiro de preparação)

  bool get _isDraftBoard => _ob.isDraft;
  bool get _analysis => _mode == GameMode.analysis;

  @override
  void initState() {
    super.initState();
    _mode = _ob.mode == 'edit' ? GameMode.edit : GameMode.analysis;
    if (_treeFolderId != null) _explorerOn = true;
    _engine.addListener(_onEngine);
    _settings.addListener(_onSettings);
    _load();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    if (_dirty) _saveNow();
    if (!_loading) _persistBoard(now: true);
    _boardTimer?.cancel();
    _engine.removeListener(_onEngine);
    _settings.removeListener(_onSettings);
    _engine.stop(owner: this);
    _board?.dispose();
    _movesScroll.dispose();
    super.dispose();
  }

  void _onEngine() => _safeRebuild();

  void _onSettings() => _safeRebuild();

  /// Reconstrói mesmo quando a notificação chega no meio de um frame.
  void _safeRebuild() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle ||
        SchedulerBinding.instance.schedulerPhase == SchedulerPhase.postFrameCallbacks) {
      setState(() {});
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  Future<void> _load() async {
    GameRecord? rec;
    MoveTree tree;
    if (_ob.gameId != null) {
      rec = await _db.game(_ob.gameId!);
      if (rec == null) {
        await widget.host.closeBoard(_ob);
        return;
      }
      rec.openedAt = DateTime.now().millisecondsSinceEpoch;
      await _db.markOpened(rec.id!);
      final saved = _parse(rec.movetext, rec.startFen);
      if (_mode == GameMode.analysis && _ob.movetext.isNotEmpty) {
        // análise não salva que ficou guardada desde a última vez
        tree = _parse(_ob.movetext, rec.startFen);
        tree.markDraftAgainst(saved);
        _draftDirty = true;
      } else {
        tree = saved;
      }
      _snapshot = rec.movetext;
    } else {
      tree = _parse(_ob.movetext, _ob.startFen);
    }

    final siblings = <GameRecord>[];
    var folderLabel = '';
    if (rec != null) {
      final ids = _ob.siblingIds;
      if (ids.contains(rec.id)) {
        siblings.addAll(await _db.gamesByIds(ids));
      } else {
        siblings.addAll(await _db.games(rec.folderId, sort: _settings.folderSort));
      }
      final fpath = await _db.folderPath(rec.folderId);
      folderLabel = fpath.map((f) => f.name).join(' › ');
      _readOnly = fpath.isNotEmpty && fpath.last.kind == 'source';
      if (_readOnly) _mode = GameMode.analysis;
    }
    if (!mounted) return;
    _record = rec;
    _tree = tree;
    final path = _ob.path.isNotEmpty ? _ob.path : (rec?.lastPath ?? '');
    _current = tree.nodeAt(MoveTree.parsePath(path));
    _snapshotPath = _current.path;
    _orientation = rec?.mySide == 'black' ? Side.black : Side.white;
    _autoOpening = Openings.instance.lookup(tree.mainline)?.name;
    _siblings = siblings;
    _folderLabel = folderLabel;
    final tf = _treeFolderId;
    if (tf != null) _treeName = (await LibraryDb.instance.folder(tf))?.name ?? '';
    if (!mounted) return;
    _board = ChessboardController(game: _gameData());
    _engineOn = _settings.engineEnabled && (GameScreen.engineOnSession ?? _settings.engineOnOpen);
    setState(() => _loading = false);
    if (_engineOn) _startEngine();
    _scrollToCurrent();
  }

  MoveTree _parse(String movetext, String fen) {
    try {
      return MoveTree.fromPgn(movetext, fen: fen);
    } catch (_) {
      return MoveTree.fromFen(null);
    }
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
    _persistBoard();
    _scrollToCurrent();
  }

  void _onMove(Move move, {bool? viaDragAndDrop}) {
    final before = _current.children.length;
    final node = _tree.play(_current, move, draft: _analysis && !_isDraftBoard);
    final created = _current.children.length != before;
    setState(() => _current = node);
    _board?.updatePosition(_gameData(), animate: viaDragAndDrop != true);
    if (_engineOn) _engine.analyze(node.position, owner: this);
    if (created) {
      _changed();
      if (!node.isMainContinuation) {
        toast(context, tr(_isDraftBoard || _analysis ? 'Nova variante (rascunho)' : 'Nova variante salva na partida'));
      }
    }
    _persistBoard();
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
    if (_isDraftBoard) {
      setState(() {});
      _persistBoard();
      return;
    }
    if (_analysis) {
      setState(() => _draftDirty = true);
      _persistBoard();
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

  /// Guarda o estado do tabuleiro (para reabrir igual, mesmo se o app fechar).
  void _persistBoard({bool now = false}) {
    _ob.path = MoveTree.formatPath(_current.path);
    if (_treeFolderId == null) _ob.mode = _mode == GameMode.edit ? 'edit' : 'analysis';
    if (_isDraftBoard) {
      _ob.movetext = _tree.toMovetext();
      _ob.startFen = _tree.customStart ? _tree.root.position.fen : '';
    } else {
      _ob.movetext = _analysis && _draftDirty ? _tree.toMovetext() : '';
    }
    _boardTimer?.cancel();
    void write() {
      final rec = _record;
      if (rec != null && !_analysis && rec.lastPath != _ob.path) {
        rec.lastPath = _ob.path;
        _db.updateGame(rec, touch: false);
      }
      widget.host.saveBoard(_ob);
    }

    if (now) {
      write();
    } else {
      _boardTimer = Timer(const Duration(milliseconds: 600), write);
    }
  }

  // ------------------------------------------------------------- modos

  Future<void> _setMode(GameMode m) async {
    if (m == _mode) return;
    if (_readOnly && m == GameMode.edit) {
      toast(
          context,
          tr('Partida baixada do site: fica como foi jogada. Para estudar linhas, '
          'use Analisar ou copie a partida para outra pasta.'),
          important: true);
      return;
    }
    if (m == GameMode.analysis) {
      await _saveNow();
      if (!mounted) return;
      setState(() {
        _mode = GameMode.analysis;
        _snapshot = _tree.toMovetext();
        _snapshotPath = _current.path;
        _draftDirty = false;
      });
      _persistBoard();
      return;
    }
    // voltando para Editar
    if (_draftDirty && !_settings.confirmDiscard) {
      _discardDraft();
    } else if (_draftDirty) {
      final choice = await _askDraft();
      if (choice == null || !mounted) return;
      if (choice == 'save') {
        _saveDraft(quiet: true);
      } else {
        _discardDraft();
      }
    }
    setState(() => _mode = GameMode.edit);
    _persistBoard();
  }

  Future<String?> _askDraft() => showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Análise não salva')),
          content: Text(tr('Você fez alterações no modo Analisar. O que fazer com elas?')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancelar'))),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'discard'),
              child: Text(tr('Descartar'), style: TextStyle(color: AppColors.loss)),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: Text(tr('Salvar na partida'))),
          ],
        ),
      );

  void _saveDraft({bool quiet = false}) {
    _tree.clearDraft();
    _dirty = true;
    _saveNow();
    setState(() {
      _snapshot = _tree.toMovetext();
      _snapshotPath = _current.path;
      _draftDirty = false;
    });
    _persistBoard();
    if (!quiet) toast(context, tr('Análise salva na partida.'));
  }

  void _discardDraft() {
    final tree = _parse(_snapshot, _record?.startFen ?? '');
    _tree = tree;
    _current = tree.nodeAt(_snapshotPath);
    _draftDirty = false;
    _board?.updatePosition(_gameData(), animate: false, resetPremove: true);
    if (_engineOn) _engine.analyze(_current.position, owner: this);
    setState(() {});
    _persistBoard();
  }

  Future<bool> _confirmLeave() async {
    if (!_draftDirty || !_analysis) return true;
    if (!_settings.confirmDiscard) {
      _draftDirty = false;
      _ob.movetext = '';
      return true;
    }
    final choice = await _askDraft();
    if (choice == null) return false;
    if (choice == 'save') {
      _tree.clearDraft();
      _dirty = true;
      await _saveNow();
    }
    _draftDirty = false;
    _ob.movetext = '';
    return true;
  }

  // -------------------------------------------------------------- motor

  void _startEngine() {
    _engine.analyze(_current.position, owner: this);
    _engine.start();
  }

  void _toggleEngine() {
    if (!_settings.engineEnabled) {
      toast(context, tr('O Stockfish está desligado em Ajustes › Motor de análise.'), important: true);
      return;
    }
    setState(() => _engineOn = !_engineOn);
    GameScreen.engineOnSession = _engineOn;
    if (_engineOn) {
      _startEngine();
    } else {
      _engine.stop(owner: this);
    }
  }

  Future<void> _openEngineSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EngineSettingsScreen()));
    if (!mounted) return;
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
      isScrollControlled: true,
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
                    ActionChip(label: Text(tr('Limpar')), onPressed: () => Navigator.pop(ctx, 'nag0')),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.call_split, color: AppColors.accent),
                title: Text(tr('Adicionar variante')),
                subtitle: Text(tr('Volta para antes de ${node.san} para você jogar outro lance')),
                onTap: () => Navigator.pop(ctx, 'variant'),
              ),
              ListTile(
                leading: const Icon(Icons.comment_outlined),
                title: Text(tr(_commentOf(node).isEmpty ? 'Adicionar comentário' : 'Alterar comentário')),
                subtitle: _commentOf(node).isEmpty
                    ? null
                    : Text(_commentOf(node), maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => Navigator.pop(ctx, 'comment'),
              ),
              if (_commentOf(node).isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.delete_outline, color: AppColors.loss),
                  title: Text(tr('Excluir comentário')),
                  onTap: () => Navigator.pop(ctx, 'uncomment'),
                ),
              if (!_isMainline(node))
                ListTile(
                  leading: const Icon(Icons.vertical_align_top),
                  title: Text(tr('Tornar linha principal')),
                  onTap: () => Navigator.pop(ctx, 'main'),
                ),
              if (!_isMainline(node))
                ListTile(
                  leading: const Icon(Icons.arrow_upward),
                  title: Text(tr('Subir variante')),
                  onTap: () => Navigator.pop(ctx, 'up'),
                ),
              ListTile(
                leading: const Icon(Icons.content_copy),
                title: Text(tr('Copiar PGN desta linha')),
                subtitle: Text(tr('Do início até o fim desta variante, sem as outras')),
                onTap: () => Navigator.pop(ctx, 'copyline'),
              ),
              ListTile(
                leading: const Icon(Icons.grid_on),
                title: Text(tr('Copiar FEN desta posição')),
                onTap: () => Navigator.pop(ctx, 'copyfen'),
              ),
              ListTile(
                leading: const Icon(Icons.content_cut, color: AppColors.loss),
                title: Text(tr('Excluir a partir daqui'), style: TextStyle(color: AppColors.loss)),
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
        tr(_isDraftBoard || _analysis
            ? 'Jogue o lance alternativo: ele vira uma variante de ${node.san} (rascunho).'
            : 'Jogue o lance alternativo: ele vira uma variante de ${node.san} e é salvo na partida.'),
      );
    } else if (action == 'copyline') {
      await Clipboard.setData(ClipboardData(text: _linePgn(node)));
      if (mounted) toast(context, tr('PGN da linha copiado.'), important: true);
    } else if (action == 'copyfen') {
      await Clipboard.setData(ClipboardData(text: node.position.fen));
      if (mounted) toast(context, tr('FEN copiado.'), important: true);
    } else if (action == 'comment') {
      await _editComment(node);
    } else if (action == 'uncomment') {
      _setComment(node, '');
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

  /// PGN só da linha deste lance: do início até ele e depois a continuação principal dele.
  String _linePgn(MoveNode node) {
    final line = <MoveNode>[];
    for (MoveNode? n = node; n != null && n.move != null; n = n.parent) {
      line.insert(0, n);
    }
    for (var n = node; n.children.isNotEmpty;) {
      n = n.children.first;
      line.add(n);
    }
    final startFen = _tree.root.position.fen;
    final custom = startFen != kInitialFEN;
    final out = MoveTree.fromFen(custom ? startFen : null);
    var cur = out.root;
    for (final n in line) {
      cur = out.play(cur, n.move!)
        ..comments = [...n.comments]
        ..nags.addAll(n.nags);
    }
    final headers = custom ? '[SetUp "1"]\n[FEN "$startFen"]\n\n' : '';
    return '$headers${out.toMovetext()}';
  }

  bool _isMainline(MoveNode node) {
    MoveNode n = node;
    while (n.parent != null) {
      if (!n.isMainContinuation) return false;
      n = n.parent!;
    }
    return true;
  }

  /// Limite de um comentário (os que vieram maiores num PGN podem ser só encurtados).
  /// Na lista de lances os longos aparecem recolhidos, com "… mais".
  static const commentLimit = 500;

  /// O comentário (único) do lance, sem os comandos [%clk], [%eval]…
  String _commentOf(MoveNode node) {
    final parts = node.isRoot ? _tree.gameComments : [...node.startingComments, ...node.comments];
    return parts.map(cleanComment).where((c) => c.isNotEmpty).join(' ');
  }

  void _setComment(MoveNode node, String text) {
    setState(() {
      if (node.isRoot) {
        _tree.gameComments = text.isEmpty ? [] : [text];
        return;
      }
      // preserva comandos como [%clk], [%eval] e [%cal]
      final commands = [...node.startingComments, ...node.comments]
          .expand((c) => RegExp(r'\[%[^\]]*\]').allMatches(c).map((m) => m.group(0)!));
      node.startingComments = [];
      node.comments = [
        if (text.isNotEmpty) text,
        if (commands.isNotEmpty) commands.join(' '),
      ];
    });
    _changed();
    toast(context, tr(text.isEmpty ? 'Comentário excluído.' : 'Comentário salvo.'));
  }

  Future<void> _editComment(MoveNode node) async {
    final old = _commentOf(node);
    final text = await askText(context,
        title: tr(node.isRoot ? 'Comentário inicial' : 'Comentário em ${node.san}'),
        initial: old,
        maxLines: 8,
        maxLength: old.length > commentLimit ? old.length : commentLimit,
        deleteLabel: old.isEmpty ? null : 'Excluir');
    if (text == null || text == old || !mounted) return;
    _setComment(node, text);
  }

  // --------------------------------------------------------------- menu

  Future<void> _menu(String action) async {
    final rec = _record;
    switch (action) {
      case 'flip':
        setState(() => _orientation = _orientation.opposite);
      case 'web':
        final link = rec == null ? null : gameLink(rec);
        if (link != null) await openGameLink(context, link);
      case 'info':
        if (rec == null) return;
        if (_dirty) await _saveNow();
        if (!mounted) return;
        await Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => GameInfoScreen(game: rec, readOnly: _readOnly)));
        if (mounted) setState(() {});
      case 'comment':
        await _editComment(_current);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: _currentPgn()));
        if (mounted) toast(context, tr('PGN copiado.'));
      case 'fen':
        await Clipboard.setData(ClipboardData(text: _current.position.fen));
        if (mounted) toast(context, tr('FEN copiado.'));
      case 'share':
        if (rec != null) {
          if (_dirty) await _saveNow();
          if (!mounted) return;
          final copy = rec.copy()..movetext = _tree.toMovetext();
          await shareGames(context, [copy], fileName: rec.title);
        }
      case 'liOpen' || 'liStudy':
        if (rec == null) return;
        if (_dirty) await _saveNow();
        if (!mounted) return;
        final copy = rec.copy()..movetext = _tree.toMovetext();
        if (action == 'liOpen') {
          await openInLichess(context, copy);
        } else {
          await sendToLichessStudy(context, [copy], suggestedName: rec.title);
        }
      case 'saveLine':
        await _saveTreeLine();
      case 'copyto':
        if (rec == null) return;
        final dest = await pickFolder(context, title: tr('Copiar para…'));
        if (dest == null) return;
        final copy = rec.copy()
          ..id = null
          ..uid = ''
          ..folderId = dest.id
          ..createdAt = DateTime.now().millisecondsSinceEpoch
          ..openedAt = 0;
        await _db.insertGame(copy);
        if (mounted) toast(context, tr('Copiada. A cópia pode ser editada à vontade.'), important: true);
      case 'move':
        if (rec == null) return;
        final choice = await pickFolder(context, title: tr('Mover partida para…'));
        if (choice == null) return;
        await _db.moveGame(rec.id!, choice.id);
        rec.folderId = choice.id;
        if (mounted) toast(context, tr('Partida movida.'));
      case 'delete':
        if (rec == null) return;
        if (await confirm(
            context,
            'Excluir partida?',
            _readOnly
                ? '${rec.title} será apagada e não volta no próximo Atualizar.'
                : '${rec.title} será apagada deste celular.')) {
          _dirty = false;
          await deleteGameRemembering(rec);
          await widget.host.closeBoard(_ob);
        }
      case 'saveDraft':
        await _saveDraftBoard();
      case 'editor':
        final fen = await Navigator.of(context).push<String>(MaterialPageRoute(
            builder: (_) => BoardEditorScreen(initialFen: _current.position.fen, confirmLabel: tr('Abrir rascunho'))));
        if (fen == null || !mounted) return;
        HomeShell.openDraft(context, '', startFen: fen);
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

  /// Rascunho → partida salva na biblioteca.
  Widget _treeStrip() {
    return Container(
      color: AppColors.strip,
      padding: const EdgeInsets.only(left: 12, right: 4),
      child: Row(
        children: [
          const Icon(Icons.account_tree_outlined, size: 18, color: AppColors.accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(tr('Árvore (só leitura) · sua linha é rascunho'),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ),
          TextButton.icon(
            onPressed: _tree.root.children.isEmpty ? null : _saveTreeLine,
            icon: const Icon(Icons.save_alt, size: 18),
            label: Text(tr('Salvar linha')),
          ),
        ],
      ),
    );
  }

  /// Guarda a linha analisada como partida comum (editável) numa pasta, ex.: Prep.
  Future<void> _saveTreeLine() async {
    final choice = await pickFolder(context, title: tr('Salvar a linha em… (ex.: Prep)'));
    if (choice == null || !mounted) return;
    final g = await createGame(choice.id, fen: _tree.customStart ? _tree.root.position.fen : '');
    final copy = MoveTree.fromPgn(_tree.toMovetext(), fen: g.startFen.isEmpty ? null : g.startFen)..clearDraft();
    g.movetext = copy.toMovetext();
    await _db.updateGame(g);
    final name = choice.id == null ? 'Biblioteca' : await _db.folderName(choice.id);
    if (mounted) toast(context, tr('Linha salva em $name.'), important: true);
  }

  Future<void> _saveDraftBoard() async {
    final choice = await pickFolder(context, title: tr('Salvar na biblioteca em…'));
    if (choice == null || !mounted) return;
    final g = await createGame(choice.id, fen: _tree.customStart ? _tree.root.position.fen : '');
    _tree.clearDraft();
    _applyTreeToRecord(g);
    await _db.updateGame(g);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GameInfoScreen(game: g)));
    if (!mounted) return;
    toast(context, tr('Partida salva na biblioteca.'));
    await widget.host.showGame(_ob, g.id!, mode: GameMode.edit);
  }

  Future<void> _openSibling(int offset) async {
    final rec = _record;
    if (rec == null) return;
    final i = _siblings.indexWhere((g) => g.id == rec.id);
    final j = i + offset;
    if (i < 0 || j < 0 || j >= _siblings.length) return;
    if (!await _confirmLeave()) return;
    if (_dirty) await _saveNow();
    _ob.siblingIds = _siblings.map((g) => g.id!).toList();
    await widget.host.showGame(_ob, _siblings[j].id!, mode: _mode);
  }

  // -------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    if (_loading || _board == null) {
      return Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const Icon(Icons.menu), onPressed: widget.host.openDrawer),
        ),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(tr('Carregando partida…'), style: TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => widget.host.closeBoard(_ob),
              icon: const Icon(Icons.close),
              label: Text(tr('Cancelar')),
            ),
          ]),
        ),
      );
    }
    return Scaffold(
      // o teclado (ao comentar) não espreme o tabuleiro: o diálogo fica por cima
      resizeToAvoidBottomInset: false,
      appBar: _appBar(),
      body: LayoutBuilder(builder: (context, c) {
        const stripH = 40.0;
        const bottomH = 48.0;
        const handleH = 18.0;
        final compactScreen = c.maxHeight < 560;
        final expanded = _engineExpanded && !compactScreen;
        final engineLines = _engineOn ? (expanded ? _settings.multiPv : 1) : 0;
        final engineH = _engineOn ? 34.0 + 24.0 * engineLines : 0.0;
        final evalBar = _engineOn && _settings.showEvalBar ? 10.0 : 0.0;
        final (wClock, bClock) = _settings.showClocks ? clocksAt(_current) : (null, null);
        final hasClock = wClock != null || bClock != null;
        // em telas baixas com o explorador aberto as faixas saem, para sobrar espaço
        final bars = (_settings.showPlayerNames || _settings.showMaterial || hasClock) &&
            !(compactScreen && _explorerOn);
        final barsH = bars ? 48.0 : 0.0;
        // no tabuleiro de árvore a sua linha continua visível embaixo da árvore
        // o explorador divide o espaço com a barra "Lances", que recolhe a lista quando você quiser
        const explorerFull = false;
        // explorador dividindo espaço com os lances precisa de mais altura
        // espaço mínimo abaixo do tabuleiro no tamanho máximo; o resto quem decide é a
        // alça (arraste para cima para ver mais do explorador, para baixo para o tabuleiro)
        final belowBoard = !_explorerOn ? 56.0 : 110.0;
        // maior tabuleiro possível deixando ao menos 2 linhas de lances (ou o explorador visível)
        final maxBoard = math.max(
            150.0, math.min(c.maxWidth - evalBar, c.maxHeight - stripH - bottomH - engineH - handleH - barsH - belowBoard));
        const minBoard = 150.0;
        // o usuário escolhe o tamanho arrastando a alça abaixo do tabuleiro
        final boardSize = minBoard + (maxBoard - minBoard) * (_boardFraction ?? _savedFraction);
        // no tabuleiro de árvore a sua linha continua visível embaixo da árvore

        return Column(
          children: [
            SizedBox(key: const ValueKey('strip'), height: stripH, child: _isDraftBoard ? _draftStrip() : _modeStrip()),
            if (_engineOn)
              KeyedSubtree(
                  key: const ValueKey('engine'), child: _enginePanel(expanded, canExpand: !compactScreen)),
            // a chave mantém o mesmo tabuleiro quando o painel do motor aparece/some
            if (bars)
              _barRow(const ValueKey('bar-top'), _orientation.opposite, boardSize + evalBar, wClock, bClock),
            KeyedSubtree(key: const ValueKey('board'), child: _boardArea(boardSize, evalBar)),
            if (bars) _barRow(const ValueKey('bar-bottom'), _orientation, boardSize + evalBar, wClock, bClock),
            _resizeHandle(handleH, maxBoard - minBoard),
            Expanded(
              child: !_explorerOn
                  ? _movesView()
                  : explorerFull
                      ? ExplorerPanel(
                          position: _current.position, onMove: (m) => _onMove(m), treeFolderId: _treeFolderId)
                      : Column(
                          children: [
                            Expanded(
                              flex: 3,
                              child: ExplorerPanel(
                                  position: _current.position,
                                  onMove: (m) => _onMove(m),
                                  treeFolderId: _treeFolderId),
                            ),
                            _movesToggle(),
                            if (!_settings.movesCollapsed)
                              compactScreen
                                  ? SizedBox(height: 44, child: _movesView())
                                  : Expanded(flex: 1, child: _movesView()),
                          ],
                        ),
            ),
            SizedBox(height: bottomH, child: _bottomBar()),
          ],
        );
      }),
    );
  }

  /// Alça para aumentar/diminuir o tabuleiro arrastando (toque duplo: tamanho máximo).
  Widget _resizeHandle(double height, double range) {
    return GestureDetector(
      key: const ValueKey('board-resize-handle'),
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: range <= 0
          ? null
          : (d) => setState(() {
                final f = (_boardFraction ?? _savedFraction) + d.delta.dy / range;
                _boardFraction = f.clamp(0.0, 1.0);
              }),
      onVerticalDragEnd: (_) {
        if (_boardFraction != null) _savedFraction = _boardFraction!;
      },
      onDoubleTap: () {
        setState(() => _boardFraction = 1.0);
        _savedFraction = 1.0;
      },
      child: Container(
        height: height,
        width: double.infinity,
        color: AppColors.strip,
        alignment: Alignment.center,
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(color: AppColors.textFaint, borderRadius: BorderRadius.circular(2)),
        ),
      ),
    );
  }

  Widget _barRow(Key key, Side side, double width, double? wClock, double? bClock) {
    final rec = _record;
    final white = side == Side.white;
    final name = rec == null
        ? (white ? 'Brancas' : 'Pretas')
        : (white ? rec.white : rec.black).trim().isEmpty
            ? (white ? 'Brancas' : 'Pretas')
            : (white ? rec.white : rec.black);
    return SizedBox(
      key: key,
      height: 24,
      child: Center(
        child: SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: PlayerBar(
              side: side,
              position: _current.position,
              name: name,
              rating: rec == null ? '' : (white ? rec.whiteElo : rec.blackElo),
              clock: white ? wClock : bClock,
              showName: _settings.showPlayerNames,
              showMaterial: _settings.showMaterial,
              pieceAssets: _settings.pieceSet.assets,
            ),
          ),
        ),
      ),
    );
  }

  /// Barra entre o explorador e a lista de lances: toque para recolher/mostrar os lances.
  Widget _movesToggle() {
    final collapsed = _settings.movesCollapsed;
    final last = _current.move == null
        ? 'início'
        : '${_current.moveNumber}${_current.isWhiteMove ? '.' : '…'} ${_current.san}';
    return Material(
      color: AppColors.strip,
      child: InkWell(
        key: const ValueKey('moves-toggle'),
        onTap: () => setState(() => _settings.movesCollapsed = !collapsed),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
          child: Row(children: [
            Text(tr(collapsed ? 'Lances · $last' : 'Lances'),
                style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const Spacer(),
            Icon(collapsed ? Icons.expand_less : Icons.expand_more, size: 18, color: AppColors.textMuted),
          ]),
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
          onCommentTap: _editComment,
        ),
      ),
    );
  }

  PreferredSizeWidget _appBar() {
    // (altura menor para sobrar espaço para o tabuleiro)
    final rec = _record;
    String subtitle;
    if (rec != null) {
      final parts = <String>[
        if (_folderLabel.isNotEmpty) _folderLabel,
        if (rec.round.isNotEmpty) 'R${rec.round}',
        displayResult(rec.result),
      ];
      subtitle = parts.join(' · ');
    } else if (_treeFolderId != null) {
      subtitle = 'Árvore de preparação · a linha só é salva se você pedir';
    } else {
      subtitle = 'Rascunho · não está na biblioteca';
    }
    final i = rec == null ? -1 : _siblings.indexWhere((g) => g.id == rec.id);
    final hasSiblings = _siblings.length > 1 && i >= 0;
    return AppBar(
      titleSpacing: 0,
      toolbarHeight: 50,
      leading: IconButton(
        tooltip: tr('Tabuleiros abertos'),
        onPressed: widget.host.openDrawer,
        icon: Badge(
          isLabelVisible: widget.host.openBoardCount > 1,
          label: Text('${widget.host.openBoardCount}'),
          backgroundColor: AppColors.accent,
          child: const Icon(Icons.menu),
        ),
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(rec?.title ?? (_treeFolderId != null && _treeName.isNotEmpty ? tr('Árvore · $_treeName') : tr('Rascunho')),
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16)),
          Text(tr(subtitle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppColors.textMuted, fontWeight: FontWeight.w400)),
        ],
      ),
      actions: [
        if (hasSiblings) ...[
          IconButton(
            tooltip: tr('Partida anterior da pasta'),
            visualDensity: VisualDensity.compact,
            onPressed: i > 0 ? () => _openSibling(-1) : null,
            icon: const Icon(Icons.skip_previous_outlined),
          ),
          IconButton(
            tooltip: tr('Próxima partida da pasta'),
            visualDensity: VisualDensity.compact,
            onPressed: i < _siblings.length - 1 ? () => _openSibling(1) : null,
            icon: const Icon(Icons.skip_next_outlined),
          ),
        ],
        if (rec != null)
          IconButton(
            tooltip: tr('Informações da partida'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.info_outline),
            onPressed: () => _menu('info'),
          ),
        PopupMenuButton<String>(
          tooltip: tr('Mais opções'),
          onSelected: _menu,
          itemBuilder: (_) => [
            PopupMenuItem(value: 'flip', child: Text(tr('Virar tabuleiro'))),
            PopupMenuItem(value: 'editor', child: Text(tr('Montar posição (novo rascunho)'))),
            PopupMenuItem(
                value: 'comment',
                child: Text(tr(_commentOf(_current).isEmpty ? 'Comentar lance' : 'Alterar comentário'))),
            if (_isDraftBoard && _treeFolderId == null)
              PopupMenuItem(value: 'saveDraft', child: Text(tr('Salvar na biblioteca'))),
            if (_treeFolderId != null)
              PopupMenuItem(value: 'saveLine', child: Text(tr('Salvar linha numa pasta'))),
            PopupMenuItem(value: 'copy', child: Text(tr('Copiar PGN'))),
            PopupMenuItem(value: 'fen', child: Text(tr('Copiar FEN da posição'))),
            if (rec != null) PopupMenuItem(value: 'share', child: Text(tr('Exportar PGN'))),
            if (rec != null) PopupMenuItem(value: 'liOpen', child: Text(tr('Abrir no Lichess (análise)'))),
            if (rec != null)
              PopupMenuItem(
                  value: 'liStudy',
                  child: Row(children: [
                    const SiteIcon('lichess', size: 20),
                    const SizedBox(width: 12),
                    Text(tr('Enviar para estudo do Lichess')),
                  ])),
            if (rec != null && gameLink(rec) != null)
              PopupMenuItem(value: 'web', child: Text(tr(gameLinkLabel(gameLink(rec)!)))),
            if (rec != null && _readOnly)
              PopupMenuItem(value: 'copyto', child: Text(tr('Copiar para outra pasta')))
            else if (rec != null)
              PopupMenuItem(value: 'move', child: Text(tr('Mover para outra pasta'))),
            if (rec != null) PopupMenuItem(value: 'delete', child: Text(tr('Excluir partida'))),
          ],
        ),
      ],
    );
  }

  Widget _modeStrip() {
    Widget seg(GameMode m, IconData icon, String label, Color color, Color fg) {
      final active = _mode == m;
      return Material(
        color: active ? color : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => _setMode(m),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: active ? fg : AppColors.text),
                const SizedBox(width: 5),
                Text(tr(label),
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: active ? fg : AppColors.text)),
              ],
            ),
          ),
        ),
      );
    }

    Widget right;
    if (_mode == GameMode.edit) {
      final saving = _saving || _dirty;
      right = Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        if (!saving) const Icon(Icons.check, size: 15, color: AppColors.good),
        const SizedBox(width: 4),
        Flexible(
          child: Text(tr(saving ? 'Salvando…' : 'Salvo'),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.good)),
        ),
      ]);
    } else if (_readOnly) {
      right = Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        if (_draftDirty)
          TextButton(
            onPressed: _discardDraft,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFF0D6A8),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Text(tr('Descartar'), style: TextStyle(fontSize: 12)),
          )
        else ...[
          const Icon(Icons.lock_outline, size: 14, color: AppColors.textMuted),
          const SizedBox(width: 4),
          Flexible(
            child: Text(tr('Partida baixada · só leitura'),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
          ),
        ],
      ]);
    } else if (_draftDirty) {
      right = Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        TextButton(
          onPressed: _discardDraft,
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFFF0D6A8),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          child: Text(tr('Descartar'), style: TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 2),
        FilledButton(
          onPressed: () => _saveDraft(),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.analysis,
            foregroundColor: AppColors.background,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          child: Text(tr('Salvar'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ),
      ]);
    } else {
      right = Text(tr('Rascunho: não altera a partida'),
          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: AppColors.analysis));
    }

    return Container(
      color: _analysis && _draftDirty ? AppColors.analysisBg : AppColors.strip,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(6)),
            child: Row(children: [
              seg(GameMode.edit, _readOnly ? Icons.lock_outline : Icons.edit_outlined, 'Editar', AppColors.good,
                  Colors.white),
              seg(GameMode.analysis, Icons.search, 'Analisar', AppColors.analysis, AppColors.background),
            ]),
          ),
          const SizedBox(width: 8),
          Expanded(child: Align(alignment: Alignment.centerRight, child: right)),
        ],
      ),
    );
  }

  Widget _draftStrip() {
    if (_treeFolderId != null) return _treeStrip();
    return Container(
      color: AppColors.strip,
      padding: const EdgeInsets.only(left: 12, right: 4),
      child: Row(
        children: [
          const Icon(Icons.edit_note, size: 18, color: AppColors.textMuted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(tr('Rascunho não salvo'),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ),
          TextButton.icon(
            onPressed: _saveDraftBoard,
            icon: const Icon(Icons.save_alt, size: 18),
            label: Text(tr('Salvar na biblioteca')),
          ),
        ],
      ),
    );
  }

  Widget _enginePanel(bool expanded, {bool canExpand = true}) {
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
    final count = expanded ? _settings.multiPv : 1;
    final lines = _engine.lines.take(count).toList();
    return Container(
      color: AppColors.surface,
      child: Column(
        children: [
          SizedBox(
            height: 34,
            child: Row(
              children: [
                const SizedBox(width: 12),
                SizedBox(
                  width: 58,
                  child: Text(eval,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppColors.textStrong)),
                ),
                Expanded(
                  child: Text(tr(status),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: _engine.error != null ? AppColors.loss : AppColors.textMuted)),
                ),
                if (_settings.multiPv > 1 && canExpand)
                  IconButton(
                    tooltip: tr(_engineExpanded ? 'Mostrar só a melhor linha' : 'Mostrar todas as linhas'),
                    visualDensity: VisualDensity.compact,
                    iconSize: 20,
                    onPressed: () => setState(() => _engineExpanded = !_engineExpanded),
                    icon: Icon(expanded ? Icons.expand_less : Icons.expand_more, color: AppColors.textMuted),
                  ),
                IconButton(
                  tooltip: tr('Configurar Stockfish'),
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  onPressed: _openEngineSettings,
                  icon: const Icon(Icons.tune, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          for (var k = 0; k < count; k++)
            SizedBox(
              height: 24,
              child: k < lines.length
                  ? InkWell(
                      onTap: () => _playEngineLine(lines[k]),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFF2F2D2B)))),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 50,
                              child: Text(lines[k].evalText,
                                  style: const TextStyle(
                                      fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textStrong)),
                            ),
                            Expanded(
                              child: Text(lines[k].pvText(),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                            ),
                          ],
                        ),
                      ),
                    )
                  : const SizedBox(),
            ),
        ],
      ),
    );
  }

  Widget _boardArea(double size, double evalBar) {
    final best = _engine.best;
    final shapes = <Shape>{};
    if (_engineOn && _settings.showArrow && best != null && identical(best.startPosition, _current.position)) {
      final m = best.firstMove;
      if (m is NormalMove) {
        shapes.add(Arrow(color: const Color(0xAA15781B), orig: m.from, dest: m.to));
      }
    }
    final board = Chessboard(
      size: size,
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
    Widget content = board;
    if (evalBar > 0) {
      final v = best?.barValue ?? 0;
      final whiteShare = (v + 1) / 2;
      final whiteOnBottom = _orientation == Side.white;
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: evalBar,
            height: size,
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
    }
    return Container(color: AppColors.background, alignment: Alignment.center, child: content);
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
      decoration: const BoxDecoration(
        color: AppColors.strip,
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: Row(
        children: [
          btn(Icons.memory, _engineOn ? 'Desligar Stockfish' : 'Ligar Stockfish', _toggleEngine,
              color: _engineOn ? AppColors.accent : null),
          btn(Icons.menu_book_outlined, _explorerOn ? 'Fechar explorador' : 'Explorador (mestres e tablebase)',
              () => setState(() {
                _explorerOn = !_explorerOn;
                _boardFraction = null; // cada modo tem o próprio tamanho
              }),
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
