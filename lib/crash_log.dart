import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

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

  static Future<File?> file() async => _file != null && await _file!.exists() ? _file : null;
}
