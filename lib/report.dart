import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'crash_log.dart';
import 'db/library_db.dart';
import 'i18n.dart';
import 'lichess_export.dart' show LichessAccount;
import 'settings.dart';
import 'updater.dart';

/// "Relatar um problema": monta um resumo do aparelho e do app (sem partidas nem
/// nomes) e abre um e-mail ou uma issue no GitHub já preenchidos. Nada é enviado
/// sem a pessoa ver e tocar em Enviar.
const reportEmail = 'gustavoksbr@gmail.com';
const repoUrl = 'https://github.com/Gustavoksbr/rookcase';
const playStoreUrl = 'https://play.google.com/store/apps/details?id=com.rookcase';

Future<String> diagnostics(BuildContext context) async {
  final s = AppSettings.instance;
  final mq = MediaQuery.of(context);
  final lines = <String>[
    'Rookcase $versionLabel · ${kStore == 'play' ? 'Play Store' : 'GitHub'}',
  ];
  try {
    final a = await DeviceInfoPlugin().androidInfo;
    lines.add('Android ${a.version.release} (SDK ${a.version.sdkInt}) · ${a.manufacturer} ${a.model}');
  } catch (_) {
    lines.add('${Platform.operatingSystem} ${Platform.operatingSystemVersion}');
  }
  lines.add('Tela ${mq.size.width.round()}×${mq.size.height.round()} dp · fonte ${mq.textScaler.scale(1).toStringAsFixed(2)}× · '
      'idioma $appLang');
  try {
    final d = await LibraryDb.instance.db;
    final games = (await d.rawQuery('SELECT COUNT(*) AS c FROM games')).first['c'];
    final folders = (await d.rawQuery('SELECT COUNT(*) AS c FROM folders')).first['c'];
    final opps = (await d.rawQuery("SELECT COUNT(*) AS c FROM folders WHERE kind = 'opponent'")).first['c'];
    final sources = (await d.rawQuery("SELECT COUNT(*) AS c FROM folders WHERE kind = 'source'")).first['c'];
    lines.add('Biblioteca: $games partidas · $folders pastas · $opps oponentes · $sources contas sincronizadas');
  } catch (_) {}
  lines.add('Stockfish: ${s.engineEnabled ? '${s.engineFlavor.name} · ${s.threads} threads · ${s.hashMb} MB · ${s.multiPv} linhas' : 'desligado'}');
  lines.add('Lichess conectado: ${LichessAccount.instance.connected ? 'sim' : 'não'}');
  final recent = await CrashLog.recent(5);
  lines.add('');
  lines.add(recent.isEmpty ? 'Erros registrados: nenhum' : 'Últimos erros registrados:');
  lines.addAll(recent);
  return lines.join('\n');
}

String _intro() => appLang == 'en'
    ? 'Describe the problem (what you did, what you expected, what happened):\n\n\n\n---\nDevice and app info (filled in automatically):\n'
    : 'Descreva o problema (o que você fez, o que esperava, o que aconteceu):\n\n\n\n---\nInformações do aparelho e do app (preenchidas automaticamente):\n';

Future<void> reportByEmail(BuildContext context) async {
  final body = '${_intro()}${await diagnostics(context)}';
  final subject = 'Rookcase: ${tr('problema')} ($versionLabel)';
  final uri = Uri.parse('mailto:$reportEmail?subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}');
  await launchUrl(uri);
}

Future<void> reportOnGitHub(BuildContext context) async {
  final body = '${_intro()}```\n${await diagnostics(context)}\n```';
  final uri = Uri.parse('$repoUrl/issues/new?title=${Uri.encodeComponent('')}&body=${Uri.encodeComponent(body)}');
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
