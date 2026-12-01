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

  static const hashOptions = <int>[16, 32, 64, 128, 256, 512];

  int get maxThreads => max(1, Platform.numberOfProcessors);

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
  }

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

  // ------------------------------------------------------------ biblioteca
  /// Seus nomes/usuários, separados por vírgula: marcam sua cor nas partidas importadas.
  String get myNames => _prefs.getString('me.names') ?? '';
  set myNames(String v) => _set('me.names', v);

  String get folderSort => _prefs.getString('library.sort') ?? 'round';
  set folderSort(String v) => _set('library.sort', v);
}
