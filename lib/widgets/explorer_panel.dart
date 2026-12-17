import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../library_actions.dart' show sharePgnText;
import '../main.dart';
import '../prep/opening_tree.dart';
import '../prep/position_index.dart';
import '../prep/views.dart';
import 'view_chips.dart';
import '../prep/opponents.dart';
import '../prep/prep_filter.dart';
import '../settings.dart';
import '../theme.dart';
import 'common.dart';
import '../crash_log.dart';
import '../i18n.dart';

enum ExplorerTab { masters, tree, tablebase }

/// Painel com o banco de partidas de mestres e a tablebase do Lichess
/// (consultados pela internet, sem login).
class ExplorerPanel extends StatefulWidget {
  const ExplorerPanel({super.key, required this.position, required this.onMove, this.treeFolderId});
  final Position position;
  final ValueChanged<Move> onMove;

  /// Tabuleiro de árvore: fixa a pasta e abre direto na aba Árvore.
  final int? treeFolderId;

  /// Esquece as árvores na memória (como ao fechar e abrir o app). Para os testes.
  static void forgetTrees() => _ExplorerPanelState._treeCache.clear();

  @override
  State<ExplorerPanel> createState() => _ExplorerPanelState();
}

class _ExplorerPanelState extends State<ExplorerPanel> {

  static final _cache = <String, Map<String, dynamic>>{};
  static final _client = http.Client();
  static const _ua = 'ChessBookcase (Android app; github.com/Gustavoksbr/rookcase)';

  static ExplorerTab? _lastTab;
  late ExplorerTab? _manualTab = widget.treeFolderId != null ? ExplorerTab.tree : _lastTab;

  int? get _folderId => widget.treeFolderId ?? AppSettings.instance.treeFolderId;

  // árvore de uma pasta (preparação contra oponente / repertório)
  static final _treeCache = <String, IndexedTree>{};
  IndexedTree? _tree;
  String _treeProgress = '';
  (List<TreeMove>, List<int>)? _lastHit; // mostrado enquanto a próxima posição carrega
  Map<int, GameRecord> _treeGames = {};
  String _treeFolderName = '';
  bool _treeLoading = false;
  Folder? _treeFolder;
  Folder? _treeScope; // onde ficam os filtros de ver (oponente ou a própria pasta)
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = false;
  Timer? _debounce;
  int _request = 0;

  int get _pieces => widget.position.board.occupied.size;
  bool get _tbAvailable => _pieces <= 7;
  ExplorerTab get _tab {
    if (_manualTab == ExplorerTab.tree) return ExplorerTab.tree;
    if (_tbAvailable && _manualTab != ExplorerTab.masters) return ExplorerTab.tablebase;
    return ExplorerTab.masters;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ExplorerPanel old) {
    super.didUpdateWidget(old);
    if (old.position.fen != widget.position.fen) _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _waitTimer?.cancel();
    super.dispose();
  }

  Uri _uri() {
    final fen = widget.position.fen;
    return _tab == ExplorerTab.masters
        ? Uri.https('explorer.lichess.ovh', '/masters', {'fen': fen, 'moves': '15', 'topGames': '0'})
        : Uri.https('tablebase.lichess.ovh', '/standard', {'fen': fen});
  }

  void _load() {
    _debounce?.cancel();
    if (_tab == ExplorerTab.tree) {
      if (_tree == null && !_treeLoading) _loadTree();
      setState(() {});
      return;
    }
    final uri = _uri();
    final cached = _cache[uri.toString()];
    if (cached != null) {
      setState(() {
        _data = cached;
        _error = null;
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    _debounce = Timer(const Duration(milliseconds: 250), () => _fetch(uri));
  }

  Future<void> _fetch(Uri uri) async {
    final id = ++_request;
    try {
      final res = await _client.get(uri, headers: {'User-Agent': _ua, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 15));
      if (id != _request || !mounted) return;
      if (res.statusCode == 429) {
        setState(() {
          _error = 'O Lichess pediu para esperar um pouco. Tente de novo em 1 minuto.';
          _loading = false;
        });
        return;
      }
      if (res.statusCode != 200) {
        setState(() {
          _error = 'Erro ${res.statusCode} ao consultar o Lichess.';
          _loading = false;
        });
        return;
      }
      final json = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      _cache[uri.toString()] = json;
      setState(() {
        _data = json;
        _loading = false;
      });
    } catch (_) {
      if (id != _request || !mounted) return;
      setState(() {
        _error = 'Sem internet. O explorador e a tablebase precisam de conexão.';
        _loading = false;
      });
    }
  }

  int _treeGen = 0;

  Future<void> _loadTree() async {
    final s = AppSettings.instance;
    final id = _folderId;
    if (id == null) return;
    // cada carga tem um número: se o filtro mudar no meio (ex.: Brancas → Pretas), a carga
    // antiga não sobrescreve a nova quando terminar depois
    final gen = ++_treeGen;
    final sw = Stopwatch()..start();
    _tlog('carregar árvore #$gen (pasta $id)');
    setState(() => _treeLoading = true);
    final db = LibraryDb.instance;
    final folders = {for (final f in await db.allFolders()) f.id!: f};
    final folder = folders[id];
    if (folder == null) {
      if (widget.treeFolderId == null) s.treeFolderId = null;
      if (mounted) setState(() => _treeLoading = false);
      return;
    }
    // filtro de ver: fica no oponente (ou na própria pasta)
    final scope = await viewScope(folder);
    final filter = activeFilter(scope);
    final games = (await treeGames(folder, folders, light: true))
        .where((g) => filter.matches(g, colorOfGame(g, folders), site: siteOfGame(g, folders)))
        .toList();
    _tlog('#$gen: ${games.length} partidas lidas em ${sw.elapsedMilliseconds} ms');
    if (gen != _treeGen || !mounted) return;
    _treeFolder = folder;
    _treeScope = scope;
    final stamp = games.fold<int>(0, (m, g) => g.updatedAt > m ? g.updatedAt : m);
    final key = '$id|${jsonEncode(filter.toJson())}|${games.length}|$stamp';
    var tree = _treeCache[key];
    if (tree == null) {
      // só na primeira vez: processa as partidas que ainda não estão no índice
      await PositionIndexer.instance.ensure(games.map((g) => g.id!), onProgress: (done, total) {
        if (total == 0 || !mounted) return;
        setState(() => _treeProgress = 'Preparando a árvore: $done de $total partidas (só na primeira vez)…');
      });
      tree = _treeCache[key] = IndexedTree(games);
      _tlog('#$gen: índice conferido em ${sw.elapsedMilliseconds} ms');
    } else {
      _tlog('#$gen: árvore já estava na memória');
    }
    if (!mounted || gen != _treeGen) return;
    setState(() {
      _tree = tree;
      _treeProgress = '';
      _treeGames = {for (final g in games) g.id!: g};
      _treeFolderName = folder.name;
      _treeLoading = false;
    });
  }

  /// Altera o filtro salvo na pasta e remonta a árvore.
  Future<void> _saveTreeFilter(void Function(PrepFilter) change) async {
    final folder = _treeScope;
    if (folder == null) return;
    final f = folderFilter(folder);
    change(f);
    setFolderFilter(folder, f);
    await LibraryDb.instance.updateFolder(folder);
    if (!mounted) return;
    setState(() {
      _tree = null;
      _lastHit = null;
    });
    _loadTree();
  }

  Future<void> _chooseTreeFolder() async {
    final choice = await pickFolder(context, title: tr('Árvore de qual pasta?'));
    if (choice?.id == null || !mounted) return;
    AppSettings.instance.treeFolderId = choice!.id;
    setState(() {
      _tree = null;
      _lastHit = null;
    });
    _loadTree();
  }

  /// Gera o PGN da árvore inteira (só para baixar; não aparece na tela).
  Future<void> _exportTree() async {
    final ids = _treeGames.keys.toList();
    final text = await withLoading(context, tr('Gerando o PGN de ${ids.length} partidas…'),
        () async => OpeningTree.buildMovetext(await LibraryDb.instance.gamesByIds(ids), maxNodes: 50000));
    if (text == null || !mounted) return;
    final name = 'Árvore - ${_treeFolderName.isEmpty ? 'pasta' : _treeFolderName}';
    await sharePgnText(context, '[Event "$name"]\n[Result "*"]\n\n$text\n', fileName: name);
  }

  // chave = árvore + posição: uma árvore nova (outra cor/filtro) nunca herda a espera da antiga
  final _fetching = <String>{};
  final _prefetching = <String>{};
  final _retries = <String, int>{};
  bool _dbBusy = false;

  String _fk(IndexedTree tree, String key) => '${identityHashCode(tree)}|$key';

  /// Carrega a posição da árvore e redesenha quando chegar. Se o banco estiver ocupado
  /// (ex.: o app organizando partidas recém-baixadas), espera e tenta de novo, sem desistir
  /// enquanto a tela estiver aberta nesta posição.
  ///
  /// Além do aviso de "chegou", um relógio confere a cada 300 ms se a posição já está
  /// pronta e redesenha: a tela nunca depende de um único aviso para sair do "carregando"
  /// (antes, se esse aviso se perdia, a árvore só aparecia depois de trocar de aba).
  final _fetchStarted = <String, DateTime>{};
  String _lastBuildState = '';
  Timer? _waitTimer;

  void _fetchTree(IndexedTree tree, String key) {
    _ensureWaitTimer();
    final fk = _fk(tree, key);
    if (!_fetching.add(fk)) {
      // a mesma busca está demorando demais: esquece e tenta de novo
      final t0 = _fetchStarted[fk];
      if (t0 == null || DateTime.now().difference(t0) < const Duration(seconds: 6)) return;
      _tlog('posição demorando mais de 6 s: tentando de novo');
      tree.forgetPending(key);
    }
    _fetchStarted[fk] = DateTime.now();
    final sw = Stopwatch()..start();
    tree.at(key).then((_) {
      _tlog('posição carregada em ${sw.elapsedMilliseconds} ms');
      _fetching.remove(fk);
      _fetchStarted.remove(fk);
      _retries.remove(fk);
      if (mounted) setState(() => _dbBusy = false);
    }, onError: (Object e, StackTrace st) {
      _tlog('posição falhou depois de ${sw.elapsedMilliseconds} ms: $e');
      final n = (_retries[fk] ?? 0) + 1;
      _retries[fk] = n;
      if (n == 3) friendlyError(e, st); // registra uma vez no relatório
      Future<void>.delayed(Duration(milliseconds: math.min(300 * n, 2000)), () {
        _fetching.remove(fk);
        _fetchStarted.remove(fk);
        if (mounted) setState(() => _dbBusy = n >= 2);
      });
    });
  }

  void _ensureWaitTimer() {
    if (_waitTimer != null) return;
    _waitTimer = Timer.periodic(const Duration(milliseconds: 300), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final tree = _tree;
      final key = OpeningTree.key(widget.position);
      // nada esperando (ou já chegou): para o relógio e redesenha uma última vez
      if (tree == null || _tab != ExplorerTab.tree || tree.peek(key) != null) {
        t.cancel();
        _waitTimer = null;
      }
      setState(() {});
    });
  }

  /// Já busca as posições depois dos lances mais jogados: o próximo toque é instantâneo.
  void _prefetchChildren(IndexedTree tree, List<TreeMove> moves) {
    for (final m in moves.take(4)) {
      final mv = widget.position.parseSan(m.san);
      if (mv == null) continue;
      final key = OpeningTree.key(widget.position.play(mv));
      final fk = _fk(tree, key);
      if (tree.peek(key) == null && _prefetching.add(fk)) {
        // ao terminar, redesenha: se a pessoa já tiver ido para essa posição, aparece na hora
        tree.at(key).then((_) {
          _prefetching.remove(fk);
          if (mounted) setState(() {});
        }, onError: (Object _) => _prefetching.remove(fk));
      }
    }
  }

  void _play(String san) {
    final m = widget.position.parseSan(san);
    if (m != null) widget.onMove(m);
  }

  @override
  Widget build(BuildContext context) {
    // Material (e não um Container colorido) para os toques das listas aparecerem
    return Material(
      color: AppColors.surface,
      child: Column(
        children: [
          _tabs(),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _tabs() {
    Widget tab(ExplorerTab t, String label, IconData icon, {bool enabled = true}) {
      final active = _tab == t;
      final color = active ? AppColors.textStrong : (enabled ? AppColors.textMuted : AppColors.textFaint);
      return Expanded(
        child: InkWell(
          onTap: !enabled
              ? null
              : () {
                  setState(() => _manualTab = _lastTab = t);
                  _load();
                },
          child: Container(
            height: 40,
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: active ? AppColors.accent : AppColors.divider, width: 2)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(enabled ? icon : Icons.lock_outline, size: 17, color: color),
                const SizedBox(width: 6),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr(label),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                          color: color,
                        )),
                    // em vez de um aviso, a explicação fica no próprio botão
                    if (!enabled)
                      Text(tr('até 7 peças'), style: TextStyle(fontSize: 10, color: AppColors.textFaint)),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      color: AppColors.strip,
      child: Row(children: [
        tab(ExplorerTab.masters, 'Mestres', Icons.menu_book_outlined),
        tab(ExplorerTab.tree, 'Árvore', Icons.account_tree_outlined),
        tab(ExplorerTab.tablebase, 'Tablebase', Icons.grid_view, enabled: _tbAvailable),
      ]),
    );
  }

  Widget _body() {
    if (_tab == ExplorerTab.tree) return _treeBody();
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.wifi_off, color: AppColors.textMuted),
            const SizedBox(height: 8),
            Text(tr(_error!), textAlign: TextAlign.center),
            TextButton(onPressed: _load, child: Text(tr('Tentar de novo'))),
          ]),
        ),
      );
    }
    final data = _data;
    if (data == null) return const Center(child: CircularProgressIndicator());
    return Stack(
      children: [
        _tab == ExplorerTab.masters ? _masters(data) : _tablebase(data),
        if (_loading) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 2)),
      ],
    );
  }

  // --------------------------------------------------------------- mestres

  Widget _masters(Map<String, dynamic> data) {
    if (!data.containsKey('moves') || data.containsKey('category')) {
      return const Center(child: CircularProgressIndicator());
    }
    final moves = (data['moves'] as List).cast<Map<String, dynamic>>();
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    final total = n(data['white']) + n(data['draws']) + n(data['black']);
    final opening = data['opening'] as Map<String, dynamic>?;
    if (total == 0) {
      return ListView(children: [
        if (opening != null) _openingHeader(opening),
        Padding(
          padding: EdgeInsets.all(24),
          child: Text(tr('Nenhuma partida de mestre chegou a esta posição.'), textAlign: TextAlign.center),
        ),
      ]);
    }
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (opening != null) _openingHeader(opening),
        _mastersRow('Lance', 'Partidas', null, header: true),
        for (final m in moves)
          _mastersRow(
            m['san'] as String,
            _fmtCount(n(m['white']) + n(m['draws']) + n(m['black'])),
            (n(m['white']), n(m['draws']), n(m['black'])),
            share: (n(m['white']) + n(m['draws']) + n(m['black'])) / total,
            onTap: () => _play(m['san'] as String),
          ),
        _mastersRow('Σ', _fmtCount(total), (n(data['white']), n(data['draws']), n(data['black'])), share: 1, total: true),
      ],
    );
  }

  Widget _openingHeader(Map<String, dynamic> o) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Text(tr('${o['eco'] ?? ''}  ${o['name'] ?? ''}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
      );

  Widget _mastersRow(String move, String games, (int, int, int)? wdl,
      {bool header = false, double? share, bool total = false, VoidCallback? onTap}) {
    final style = TextStyle(
      fontSize: header ? 12 : 14,
      color: header ? AppColors.textMuted : AppColors.textStrong,
      fontWeight: total || !header ? FontWeight.w600 : FontWeight.w500,
    );
    return InkWell(
      onTap: onTap,
      child: Container(
        height: header ? 28 : 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: total ? const Color(0xFF263546) : null,
          border: const Border(bottom: BorderSide(color: AppColors.divider)),
        ),
        child: Row(
          children: [
            SizedBox(width: 56, child: Text(tr(move), style: style)),
            SizedBox(
              width: 44,
              child: Text(tr(share == null ? '' : '${(share * 100).round()}%'),
                  textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ),
            SizedBox(
              width: 64,
              child: Text(tr(games),
                  textAlign: TextAlign.right,
                  style: header ? style : const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: wdl == null
                  ? Text(tr('Brancas / Empate / Pretas'), style: style)
                  : _WdlBar(white: wdl.$1, draws: wdl.$2, black: wdl.$3),
            ),
          ],
        ),
      ),
    );
  }

  static String _fmtCount(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1).replaceAll('.', ',')} mi';
    if (n >= 10000) return '${(n / 1000).round()} mil';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1).replaceAll('.', ',')} mil';
    return '$n';
  }

  // ---------------------------------------------------------------- árvore

  Widget _treeBody() {
    if (_folderId == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(tr('Veja o que um jogador joga em cada posição, a partir das partidas de uma pasta '
                '(ex.: a pasta de um oponente).'), textAlign: TextAlign.center),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _chooseTreeFolder,
              icon: const Icon(Icons.folder_open),
              label: Text(tr('Escolher pasta')),
            ),
          ]),
        ),
      );
    }
    final tree = _tree;
    final header = Container(
      color: AppColors.surface,
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Row(children: [
        Expanded(
          child: TextButton.icon(
            style: TextButton.styleFrom(alignment: Alignment.centerLeft, visualDensity: VisualDensity.compact),
            onPressed: widget.treeFolderId != null ? null : _chooseTreeFolder,
            icon: const Icon(Icons.folder_outlined, size: 18),
            label: Text(tr(_treeFolderName.isEmpty ? '…' : _treeFolderName),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
        SegmentedButton<String>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            ButtonSegment(value: '', label: Text(tr('Todas'), style: TextStyle(fontSize: 11))),
            ButtonSegment(value: 'white', label: Text(tr('Br'), style: TextStyle(fontSize: 11))),
            ButtonSegment(value: 'black', label: Text(tr('Pr'), style: TextStyle(fontSize: 11))),
          ],
          selected: {_treeScope == null ? '' : folderFilter(_treeScope!).color},
          onSelectionChanged: (v) => _saveTreeFilter((f) => f.color = v.first),
        ),
        IconButton(
          tooltip: tr('Baixar PGN da árvore'),
          visualDensity: VisualDensity.compact,
          onPressed: tree == null || tree.games == 0 ? null : _exportTree,
          icon: const Icon(Icons.download_outlined, size: 20),
        ),
      ]),
    );
    final headerWithViews = _treeScope == null || _treeFolder == null
        ? header
        : Column(mainAxisSize: MainAxisSize.min, children: [
            header,
            Container(
              color: AppColors.surface,
              child: ViewChips(
                scope: _treeScope!,
                from: _treeFolder!,
                onChanged: () {
                  setState(() {
                    _tree = null;
                    _lastHit = null;
                  });
                  _loadTree();
                },
              ),
            ),
          ]);
    final posKey = OpeningTree.key(widget.position);
    final hit = tree?.peek(posKey);
    final state = 'árvore ${tree == null ? 'nenhuma' : '${tree.games} partidas'}, posição ${hit == null ? 'esperando' : 'pronta'}';
    if (state != _lastBuildState) _tlog('tela: ${_lastBuildState = state}');
    if (tree != null && hit == null) _fetchTree(tree, posKey);
    if (hit != null) {
      _lastHit = hit;
      _prefetchChildren(tree!, hit.$1);
    }
    // enquanto a posição nova carrega, a lista anterior aparece apagada e sem toque
    // (antes ela aparecia normal, como se fosse desta posição)
    final stale = hit == null;
    final shown = tree == null ? null : hit ?? _lastHit;
    if (tree == null || shown == null) {
      return ListView(children: [
        headerWithViews,
        const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (_treeProgress.isNotEmpty || _dbBusy)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
                tr(_treeProgress.isNotEmpty
                    ? _treeProgress
                    : 'O app está organizando partidas recém-baixadas; a árvore aparece em seguida…'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12)),
          ),
      ]);
    }
    final (moves, gameIds) = shown;
    final pos = widget.position;
    final ply = (pos.fullmoves - 1) * 2 + (pos.turn == Side.black ? 1 : 0);
    final total = moves.fold<int>(0, (n, m) => n + m.count);
    // tudo rolável (cabe até em telas pequenas)
    return ListView(padding: EdgeInsets.zero, children: [
      headerWithViews,
          if (moves.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: tree.games == 0
                  ? Text(tr('Nenhuma partida nessa pasta com esse filtro.'), textAlign: TextAlign.center)
                  : gameIds.isEmpty && ply >= kIndexPlies
                      ? Text(tr('A árvore vai até o lance 25.'), textAlign: TextAlign.center)
                  : gameIds.isEmpty
                      ? Column(children: [
                          Icon(Icons.call_split, color: AppColors.analysis),
                          SizedBox(height: 6),
                          Text(tr('Fora da árvore'), style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.analysis)),
                          SizedBox(height: 4),
                          Text(tr('Nenhuma partida chegou a esta posição.'), textAlign: TextAlign.center),
                        ])
                      : Text(tr('As ${gameIds.length} partida(s) que chegaram aqui terminaram nesta posição '
                          '(ou passaram do lance 25, onde a árvore para).'), textAlign: TextAlign.center),
            )
          else ...[
            if (stale) const LinearProgressIndicator(minHeight: 2),
            _mastersRow('Lance', 'Partidas', null, header: true),
            for (final m in moves)
              Opacity(
                opacity: stale ? 0.35 : 1,
                child: IgnorePointer(
                  ignoring: stale,
                  child: _mastersRow(m.san, '${m.count}', (m.white, m.draws, m.black),
                      share: m.count / total, onTap: () => _play(m.san)),
                ),
              ),
          ],
          if (gameIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Text(tr('Partidas nesta posição (${gameIds.length})'),
                  style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ),
          for (final id in gameIds.reversed.take(30))
            if (_treeGames[id] != null)
              ListTile(
                dense: true,
                title: Text(tr(_treeGames[id]!.title), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                    tr('${displayDate(_treeGames[id]!.date)} · ${displayResult(_treeGames[id]!.result)}'
                    '${_treeGames[id]!.speed.isNotEmpty ? ' · ${_treeGames[id]!.speed}' : ''}'),
                    style: const TextStyle(fontSize: 11.5)),
                onTap: () => HomeShell.openGame(context, id),
              ),
    ]);
  }

  // ------------------------------------------------------------- tablebase

  Widget _tablebase(Map<String, dynamic> data) {
    if (!data.containsKey('category')) return const Center(child: CircularProgressIndicator());
    final moves = (data['moves'] as List? ?? const []).cast<Map<String, dynamic>>();
    final cat = data['category'] as String? ?? 'unknown';
    final white = widget.position.turn == Side.white;
    final sideName = white ? 'Brancas' : 'Pretas';

    String verdict;
    Color verdictColor;
    switch (cat) {
      case 'win':
      case 'syzygy-win':
      case 'maybe-win':
        verdict = '$sideName ganham';
        verdictColor = AppColors.good;
      case 'cursed-win':
        verdict = '$sideName ganham, mas empata pela regra dos 50 lances';
        verdictColor = AppColors.analysis;
      case 'loss':
      case 'syzygy-loss':
      case 'maybe-loss':
        verdict = '$sideName perdem';
        verdictColor = AppColors.loss;
      case 'blessed-loss':
        verdict = '$sideName perdem, mas salvam pela regra dos 50 lances';
        verdictColor = AppColors.analysis;
      case 'draw':
        verdict = 'Empate';
        verdictColor = AppColors.textStrong;
      default:
        verdict = 'Resultado desconhecido';
        verdictColor = AppColors.textMuted;
    }
    if (data['checkmate'] == true) verdict = 'Xeque-mate';
    if (data['stalemate'] == true) verdict = 'Afogamento';
    final dtm = data['dtm'];

    // A categoria de cada lance é do ponto de vista do adversário.
    final winning = moves.where((m) => _isLoss(m['category'])).toList();
    final drawing = moves.where((m) => !_isLoss(m['category']) && !_isWin(m['category'])).toList();
    final losing = moves.where((m) => _isWin(m['category'])).toList();

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(children: [
            Expanded(
              child: Text(tr(verdict),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: verdictColor)),
            ),
            if (dtm is num && dtm != 0)
              Text(tr('Mate em ${((dtm.abs() + 1) ~/ 2)}'), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          ]),
        ),
        if (winning.isNotEmpty) ...[_tbHeader('Vencendo'), for (final m in winning) _tbRow(m)],
        if (drawing.isNotEmpty) ...[_tbHeader('Empate'), for (final m in drawing) _tbRow(m)],
        if (losing.isNotEmpty) ...[_tbHeader('Perdendo'), for (final m in losing) _tbRow(m)],
        Padding(
          padding: EdgeInsets.all(12),
          child: Text(tr('Tablebases Syzygy (até 7 peças) via Lichess.'),
              style: TextStyle(fontSize: 11, color: AppColors.textFaint)),
        ),
      ],
    );
  }

  static bool _isLoss(Object? c) => c == 'loss' || c == 'maybe-loss' || c == 'syzygy-loss' || c == 'blessed-loss';
  static bool _isWin(Object? c) => c == 'win' || c == 'maybe-win' || c == 'syzygy-win' || c == 'cursed-win';

  Widget _tbHeader(String label) => Container(
        width: double.infinity,
        color: const Color(0xFF3B4A2A),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(tr(label), style: const TextStyle(fontSize: 13, color: AppColors.textStrong)),
      );

  Widget _tbRow(Map<String, dynamic> m) {
    final cat = m['category'];
    String badge;
    if (m['checkmate'] == true) {
      badge = 'Xeque-mate';
    } else if (m['stalemate'] == true) {
      badge = 'Afogamento';
    } else if (m['insufficient_material'] == true) {
      badge = 'Mat. insuficiente';
    } else if (!_isLoss(cat) && !_isWin(cat)) {
      badge = 'Empate';
    } else if (m['zeroing'] == true && _isLoss(cat)) {
      badge = 'Zera';
    } else {
      final dtm = m['dtm'];
      final dtz = m['dtz'];
      badge = dtz is num ? 'DTZ ${dtz.abs()}' : (dtm is num ? 'DTM ${dtm.abs()}' : '?');
    }
    final badgeColor = _isLoss(cat)
        ? AppColors.good
        : _isWin(cat)
            ? AppColors.surface2
            : const Color(0xFF555555);
    return InkWell(
      onTap: () => _play(m['san'] as String),
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.divider))),
        child: Row(children: [
          Expanded(
            child: Text(tr(m['san'] as String),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: badgeColor, borderRadius: BorderRadius.circular(4)),
            child: Text(tr(badge), style: const TextStyle(fontSize: 12, color: Colors.white)),
          ),
        ]),
      ),
    );
  }
}

class _WdlBar extends StatelessWidget {
  const _WdlBar({required this.white, required this.draws, required this.black});
  final int white;
  final int draws;
  final int black;

  @override
  Widget build(BuildContext context) {
    final total = white + draws + black;
    if (total == 0) return const SizedBox();
    int pct(int v) => (v * 100 / total).round();
    Widget seg(int v, Color bg, Color fg) {
      final p = pct(v);
      if (v == 0) return const SizedBox.shrink();
      return Expanded(
        flex: (v * 1000 ~/ total).clamp(1, 1000),
        child: Container(
          height: 22,
          alignment: Alignment.center,
          color: bg,
          child: p >= 12
              ? Text('$p%', style: TextStyle(fontSize: 11, color: fg, fontWeight: FontWeight.w600))
              : null,
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Row(children: [
        seg(white, const Color(0xFFE6E6E6), const Color(0xFF222222)),
        seg(draws, const Color(0xFF777777), Colors.white),
        seg(black, const Color(0xFF2A2A2A), Colors.white),
      ]),
    );
  }
}

/// Registro de tempos da árvore (só no modo de teste/depuração, para achar lentidões).
void _tlog(String m) {
  // ignore: avoid_print
  if (kDebugMode) print('[árvore] $m');
}
