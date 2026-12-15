import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'i18n.dart';

/// Guarda os erros do app num arquivo (os últimos ~200 KB), para o usuário mandar
/// pelas Configurações quando algo der errado.
class CrashLog {
  CrashLog._();
  static File? _file;

  static Future<void> init() async {
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}/erros.log');
    } catch (_) {}
    final prev = FlutterError.onError;
    FlutterError.onError = (d) {
      write('${d.exceptionAsString()}\n${d.stack ?? ''}');
      prev?.call(d);
    };
    PlatformDispatcher.instance.onError = (e, s) {
      write('$e\n$s');
      return false;
    };
  }

  static void write(String text) {
    final f = _file;
    if (f == null) return;
    try {
      if (f.existsSync() && f.lengthSync() > 200000) {
        final keep = f.readAsStringSync();
        f.writeAsStringSync(keep.substring(keep.length - 100000));
      }
      f.writeAsStringSync('--- ${DateTime.now().toIso8601String()}\n$text\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  /// Resumo dos últimos [n] erros: data e primeira linha (tipo e mensagem).
  static Future<List<String>> recent(int n) async {
    final f = _file;
    if (f == null || !await f.exists()) return const [];
    try {
      final entries = (await f.readAsString()).split('--- ').where((e) => e.trim().isNotEmpty).toList();
      return [
        for (final e in entries.reversed.take(n))
          () {
            final lines = e.split('\n');
            final when = lines.first.trim();
            final what = lines.length > 1 ? lines[1].trim() : '';
            final short = what.length > 160 ? '${what.substring(0, 160)}…' : what;
            return '• ${when.length >= 16 ? when.substring(0, 16).replaceFirst('T', ' ') : when} · $short';
          }()
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<File?> file() async => _file != null && await _file!.exists() ? _file : null;
}

/// Mensagem para mostrar ao usuário a partir de uma exceção.
///
/// - falta de internet e site lento viram frases simples;
/// - as mensagens que o próprio app escreve (Exception('…')) passam como estão;
/// - qualquer outra coisa (erro de programação) vira "erro inesperado (código XX-1a2b)":
///   o código é curto, sempre o mesmo para o mesmo erro, e o detalhe completo vai para o
///   relatório de erros. Num print, o código diz o tipo do erro (letras) e o lugar (número).
String friendlyError(Object e, [StackTrace? st]) {
  final s = '$e';
  if (e is SocketException ||
      e is HandshakeException ||
      RegExp('SocketException|ClientException|Failed host lookup|Connection (refused|reset|closed)|Network is unreachable')
          .hasMatch(s)) {
    return tr('sem conexão');
  }
  if (e is TimeoutException || s.contains('TimeoutException')) return tr('o site demorou demais para responder');
  if (e is HttpException) return tr('o site respondeu com erro');
  if (s.startsWith('Exception: ')) return tr(s.substring(11));
  final code = errorCode(e, st);
  CrashLog.write('[$code] ${e.runtimeType}: $s\n${st ?? StackTrace.current}');
  return tr('erro inesperado no app (código $code). Se continuar, envie o relatório em Ajustes.');
}

/// "LIE-3fa2": iniciais do tipo do erro + 4 dígitos do lugar onde aconteceu.
String errorCode(Object e, [StackTrace? st]) {
  final type = '${e.runtimeType}';
  final initials = RegExp('[A-Z]').allMatches(type).map((m) => m.group(0)).join();
  final frame = '${st ?? ''}'.split('\n').firstWhere((l) => l.contains('package:chess_bookcase'), orElse: () => type);
  var h = 0x811c9dc5;
  for (final c in '$type|${frame.replaceAll(RegExp(r'#\d+\s+'), '')}'.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return '${initials.isEmpty ? 'E' : initials}-${(h & 0xffff).toRadixString(16).padLeft(4, '0')}';
}
