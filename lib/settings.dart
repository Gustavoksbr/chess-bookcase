import 'dart:io';
import 'dart:math';

import 'package:chessground/chessground.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Versões do Stockfish disponíveis.
enum EngineFlavor { light, full }

/// Preferências do app (motor e tabuleiro), salvas no celular.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  late SharedPreferences _prefs;
  bool _loaded = false;
  bool get isLoaded => _loaded;

  static const hashOptions = <int>[16, 32, 64, 128, 256, 512];

  int get maxThreads => max(1, Platform.numberOfProcessors);

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _loaded = true;
  }

  // ---------------------------------------------------------------- idioma
  /// 'pt' ou 'en'; null = ainda não escolheu (mostra as boas-vindas).
  String? get lang => _prefs.getString('app.lang');
  set lang(String? v) => v == null ? _prefs.remove('app.lang').then((_) => notifyListeners()) : _set('app.lang', v);

  bool get welcomed => _b('app.welcomed', false);
  set welcomed(bool v) => _set('app.welcomed', v);

  bool _b(String k, bool d) => _prefs.getBool(k) ?? d;
  int _i(String k, int d) => _prefs.getInt(k) ?? d;

  Future<void> _set(String k, Object v) async {
    if (v is bool) await _prefs.setBool(k, v);
    if (v is int) await _prefs.setInt(k, v);
    if (v is String) await _prefs.setString(k, v);
    notifyListeners();
  }

  // ---------------------------------------------------------------- motor
  bool get engineEnabled => _b('engine.enabled', true);
  set engineEnabled(bool v) => _set('engine.enabled', v);

  EngineFlavor get engineFlavor =>
      _prefs.getString('engine.flavor') == 'full' ? EngineFlavor.full : EngineFlavor.light;
  set engineFlavor(EngineFlavor v) => _set('engine.flavor', v.name);

  int get multiPv => _i('engine.multipv', 3).clamp(1, 5);
  set multiPv(int v) => _set('engine.multipv', v);

  int get threads => _i('engine.threads', max(1, maxThreads ~/ 2)).clamp(1, maxThreads);
  set threads(int v) => _set('engine.threads', v);

  int get hashMb => _i('engine.hash', 64);
  set hashMb(int v) => _set('engine.hash', v);

  bool get infinite => _b('engine.infinite', false);
  set infinite(bool v) => _set('engine.infinite', v);

  bool get showArrow => _b('engine.arrow', true);
  set showArrow(bool v) => _set('engine.arrow', v);

  bool get showEvalBar => _b('engine.evalbar', false);
  set showEvalBar(bool v) => _set('engine.evalbar', v);

  /// Ligar o motor automaticamente ao abrir uma partida.
  bool get engineOnOpen => _b('engine.onopen', false);
  set engineOnOpen(bool v) => _set('engine.onopen', v);

  // ------------------------------------------------------------ tabuleiro
  PieceSet get pieceSet {
    final name = _prefs.getString('board.pieces');
    return PieceSet.values.firstWhere((p) => p.name == name, orElse: () => PieceSet.cburnett);
  }

  set pieceSet(PieceSet v) => _set('board.pieces', v.name);

  static const boardThemes = <String, ChessboardColorScheme>{
    'Marrom': ChessboardColorScheme.brown,
    'Azul': ChessboardColorScheme.blue,
    'Verde': ChessboardColorScheme.green,
    'Madeira': ChessboardColorScheme.wood,
    'Cinza': ChessboardColorScheme.grey,
    'Roxo': ChessboardColorScheme.purple,
    'Oliva': ChessboardColorScheme.olive,
    'Mármore': ChessboardColorScheme.marble,
  };

  String get boardThemeName {
    final n = _prefs.getString('board.theme');
    return boardThemes.containsKey(n) ? n! : 'Marrom';
  }

  set boardThemeName(String v) => _set('board.theme', v);

  ChessboardColorScheme get boardTheme => boardThemes[boardThemeName]!;

  bool get showCoordinates => _b('board.coords', true);
  set showCoordinates(bool v) => _set('board.coords', v);

  // --------------------------------------------------------- comportamento
  /// Pedir confirmação antes de descartar análises e rascunhos.
  bool get confirmDiscard => _b('ui.confirmDiscard', false);
  set confirmDiscard(bool v) => _set('ui.confirmDiscard', v);

  /// Avisos rápidos (ex.: "PGN copiado", "Nova variante"). Erros sempre aparecem.
  bool get showNotices => _b('ui.notices', false);
  set showNotices(bool v) => _set('ui.notices', v);

  /// Dicas com o nome do botão ao segurar o dedo nele.
  bool get showTooltips => _b('ui.tooltips', false);
  set showTooltips(bool v) => _set('ui.tooltips', v);

  /// O explorador ocupa o lugar da lista de lances (senão divide o espaço).
  bool get explorerReplacesMoves => _b('ui.explorerFull', true);
  set explorerReplacesMoves(bool v) => _set('ui.explorerFull', v);

  /// Faixas acima/abaixo do tabuleiro: nome e rating, material, relógio de cada lance.
  bool get showPlayerNames => _b('ui.playerNames', true);
  set showPlayerNames(bool v) => _set('ui.playerNames', v);
  bool get showMaterial => _b('ui.material', true);
  set showMaterial(bool v) => _set('ui.material', v);
  bool get showClocks => _b('ui.clocks', true);
  set showClocks(bool v) => _set('ui.clocks', v);

  /// Lista de lances recolhida enquanto o explorador está aberto.
  bool get movesCollapsed => _b('ui.movesCollapsed', false);
  set movesCollapsed(bool v) => _set('ui.movesCollapsed', v);

  /// Tamanho do tabuleiro escolhido arrastando (0 = mínimo, 1 = máximo).
  double get boardFraction => (_prefs.getDouble('board.fraction') ?? 1.0).clamp(0.0, 1.0);
  set boardFraction(double v) {
    _prefs.setDouble('board.fraction', v.clamp(0.0, 1.0));
  }

  /// O mesmo, com o explorador aberto (começa menor, para a árvore ter espaço).
  double get boardFractionExplorer => (_prefs.getDouble('board.fractionExplorer') ?? 0.45).clamp(0.0, 1.0);
  set boardFractionExplorer(double v) {
    _prefs.setDouble('board.fractionExplorer', v.clamp(0.0, 1.0));
  }

  // ------------------------------------------------------- árvore (preparação)
  int? get treeFolderId => _prefs.getInt('tree.folder');
  set treeFolderId(int? v) {
    if (v == null) {
      _prefs.remove('tree.folder');
    } else {
      _prefs.setInt('tree.folder', v);
    }
    notifyListeners();
  }

  /// '' = todas, 'white' ou 'black' (cor jogada pelo dono das partidas).
  String get treeColor => _prefs.getString('tree.color') ?? '';
  set treeColor(String v) => _set('tree.color', v);

  // ------------------------------------------------------------ biblioteca
  /// Seus nomes/usuários, separados por vírgula: marcam sua cor nas partidas importadas.
  String get myNames => _prefs.getString('me.names') ?? '';
  set myNames(String v) => _set('me.names', v);

  String get folderListSort => _prefs.getString('folders.sort') ?? 'activity';
  set folderListSort(String v) => _set('folders.sort', v);

  String get folderSort => _prefs.getString('library.sort') ?? 'round';
  set folderSort(String v) => _set('library.sort', v);
}
