import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:multistockfish/multistockfish.dart';
import 'package:path_provider/path_provider.dart';

import '../settings.dart';
import '../crash_log.dart';

/// Uma linha calculada pelo motor.
class EngineLine {
  EngineLine({
    required this.multipv,
    required this.depth,
    required this.cp,
    required this.mate,
    required this.pvSan,
    required this.firstMove,
    required this.startPosition,
  });

  final int multipv;
  final int depth;

  /// Avaliação em centipeões, do ponto de vista das brancas.
  final int? cp;

  /// Mate em N, do ponto de vista das brancas (negativo = pretas dão mate).
  final int? mate;
  final List<String> pvSan;
  final Move? firstMove;
  final Position startPosition;

  String get evalText {
    if (mate != null) return mate! > 0 ? '#$mate' : '#-${-mate!}';
    final v = (cp ?? 0) / 100;
    return v > 0 ? '+${v.toStringAsFixed(2)}' : v.toStringAsFixed(2);
  }

  /// Valor entre -1 e 1 para a barra de avaliação.
  double get barValue {
    if (mate != null) return mate! > 0 ? 1 : -1;
    final c = (cp ?? 0).clamp(-1000, 1000) / 100.0;
    return (2 / (1 + math.exp(-0.4 * c))) - 1;
  }

  String pvText({int max = 12}) {
    final buf = StringBuffer();
    var number = startPosition.fullmoves;
    var white = startPosition.turn == Side.white;
    for (var i = 0; i < pvSan.length && i < max; i++) {
      if (white) {
        buf.write('$number. ');
      } else if (i == 0) {
        buf.write('$number… ');
      }
      buf.write('${pvSan[i]} ');
      if (!white) number++;
      white = !white;
    }
    return buf.toString().trim();
  }
}

const kDepthLimit = 22;

/// Controla uma instância do Stockfish rodando no celular.
class EngineController extends ChangeNotifier {
  EngineController._();

  /// Um único motor para o app inteiro (o plugin só permite um por versão).
  static final EngineController instance = EngineController._();

  Stockfish? _sf;
  Object? _owner;
  bool _starting = false;
  String? error;

  Position? _target;
  Position? _searchPos;
  bool _searching = false;
  bool _waitingBestmove = false;
  int _appliedThreads = -1;
  int _appliedHash = -1;

  final Map<int, EngineLine> _lines = {};
  int depth = 0;
  int nps = 0;
  bool _disposed = false;

  bool get isRunning => _sf != null;
  bool get isStarting => _starting;
  bool get isSearching => _searching && !_waitingBestmove;

  List<EngineLine> get lines {
    final l = _lines.values.toList()..sort((a, b) => a.multipv.compareTo(b.multipv));
    return l;
  }

  EngineLine? get best => lines.isEmpty ? null : lines.first;

  String get engineName =>
      AppSettings.instance.engineFlavor == EngineFlavor.full ? 'Stockfish 19' : 'Stockfish 19 lite';

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    if (_sf != null || _starting) return;
    _starting = true;
    error = null;
    _notify();
    try {
      final s = AppSettings.instance;
      if (s.engineFlavor == EngineFlavor.full) {
        final file = await NnueService.instance.file();
        if (!await file.exists()) {
          throw Exception('Baixe a rede neural completa em Ajustes › Motor, ou use a versão lite.');
        }
        _sf = await Stockfish.create(
          flavor: StockfishFlavor.latestNoNNUE,
          nnuePath: file.path,
          onStdout: _onLine,
        );
      } else {
        _sf = await Stockfish.create(flavor: StockfishFlavor.light, onStdout: _onLine);
      }
      _appliedThreads = -1;
      _appliedHash = -1;
    } catch (e) {
      _sf = null;
      error = e.toString().replaceFirst('Exception: ', '');
    }
    _starting = false;
    _notify();
    if (_sf != null && _target != null) _go();
  }

  /// Analisa a posição (interrompe a análise anterior).
  void analyze(Position pos, {Object? owner}) {
    _owner = owner;
    _target = pos;
    _lines.clear();
    depth = 0;
    _notify();
    final sf = _sf;
    if (sf == null) return;
    if (_searching) {
      if (!_waitingBestmove) {
        _waitingBestmove = true;
        _send('stop');
      }
    } else {
      _go();
    }
  }

  /// Reinicia a análise com as configurações atuais.
  void refresh() {
    final t = _target;
    if (t != null) analyze(t, owner: _owner);
  }

  /// Desliga e liga de novo (ao trocar a versão do motor).
  Future<void> restart() async {
    final t = _target;
    final o = _owner;
    await shutdown();
    _target = t;
    _owner = o;
    if (t != null) await start();
  }

  void stop({Object? owner}) {
    if (owner != null && !identical(owner, _owner)) return;
    _target = null;
    _lines.clear();
    if (_searching && !_waitingBestmove) {
      _waitingBestmove = true;
      _send('stop');
    }
    _notify();
  }

  void _send(String cmd) {
    try {
      _sf?.stdin = cmd;
    } catch (e) {
      error = 'O motor parou de responder.';
      _sf = null;
      _searching = false;
      _waitingBestmove = false;
      _notify();
    }
  }

  void _go() {
    final pos = _target;
    if (pos == null || _sf == null) return;
    if (pos.isGameOver) {
      _lines.clear();
      _notify();
      return;
    }
    final s = AppSettings.instance;
    if (_appliedThreads != s.threads) {
      _send('setoption name Threads value ${s.threads}');
      _appliedThreads = s.threads;
    }
    if (_appliedHash != s.hashMb) {
      _send('setoption name Hash value ${s.hashMb}');
      _appliedHash = s.hashMb;
    }
    _send('setoption name MultiPV value ${s.multiPv}');
    _send('position fen ${pos.fen}');
    _searchPos = pos;
    _searching = true;
    _waitingBestmove = false;
    _send(s.infinite ? 'go infinite' : 'go depth $kDepthLimit');
  }

  void _onLine(String line) {
    if (_disposed) return;
    if (line.startsWith('bestmove')) {
      _searching = false;
      _waitingBestmove = false;
      if (_target != null && !identical(_target, _searchPos)) {
        _go();
      }
      _notify();
      return;
    }
    if (!line.startsWith('info ') || _waitingBestmove || !_searching) return;
    if (!line.contains(' pv ') || line.contains('bound')) return;
    final pos = _searchPos;
    if (pos == null) return;

    final t = line.split(' ');
    int? d, mpv, cp, mate, n;
    List<String> pv = const [];
    for (var i = 0; i < t.length; i++) {
      switch (t[i]) {
        case 'depth':
          d = int.tryParse(t[i + 1]);
        case 'multipv':
          mpv = int.tryParse(t[i + 1]);
        case 'nps':
          n = int.tryParse(t[i + 1]);
        case 'score':
          if (t[i + 1] == 'cp') cp = int.tryParse(t[i + 2]);
          if (t[i + 1] == 'mate') mate = int.tryParse(t[i + 2]);
        case 'pv':
          pv = t.sublist(i + 1);
          i = t.length;
      }
    }
    if (d == null) return;
    final sign = pos.turn == Side.white ? 1 : -1;
    final sans = <String>[];
    Position p = pos;
    Move? first;
    for (final uci in pv.take(16)) {
      final m = Move.parse(uci);
      if (m == null || !p.isLegal(m)) break;
      first ??= m;
      final (next, san) = p.makeSan(m);
      sans.add(san);
      p = next;
    }
    final idx = mpv ?? 1;
    _lines[idx] = EngineLine(
      multipv: idx,
      depth: d,
      cp: cp == null ? null : cp * sign,
      mate: mate == null ? null : mate * sign,
      pvSan: sans,
      firstMove: first,
      startPosition: pos,
    );
    if (idx == 1) depth = d;
    if (n != null) nps = n;
    _notify();
  }

  Future<void> shutdown() async {
    final sf = _sf;
    _sf = null;
    _searching = false;
    _waitingBestmove = false;
    _lines.clear();
    _notify();
    if (sf != null) {
      try {
        await sf.dispose();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final sf = _sf;
    _sf = null;
    if (sf != null) {
      sf.dispose().catchError((_) {});
    }
    super.dispose();
  }
}

/// Baixa e guarda a rede neural completa do Stockfish (opcional).
class NnueService extends ChangeNotifier {
  NnueService._();
  static final NnueService instance = NnueService._();

  static const sizeMb = 70;
  static final url = Uri.parse('https://lichess1.org/assets/lifat/nnue/${Stockfish.latestNNUE}');

  double? progress;
  String? error;

  Future<File> file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/${Stockfish.latestNNUE}');
  }

  Future<bool> isDownloaded() async => (await file()).exists();

  Future<void> download() async {
    if (progress != null) return;
    progress = 0;
    error = null;
    notifyListeners();
    final target = await file();
    final tmp = File('${target.path}.part');
    final client = http.Client();
    try {
      final res = await client.send(http.Request('GET', url));
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      final total = res.contentLength ?? 73087040;
      var received = 0;
      final sink = tmp.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        received += chunk.length;
        progress = received / total;
        notifyListeners();
      }
      await sink.close();
      await tmp.rename(target.path);
    } catch (e) {
      error = 'Falha no download: ${friendlyError(e)}';
      if (await tmp.exists()) await tmp.delete();
    } finally {
      client.close();
      progress = null;
      notifyListeners();
    }
  }

  Future<void> delete() async {
    final f = await file();
    if (await f.exists()) await f.delete();
    notifyListeners();
  }
}
