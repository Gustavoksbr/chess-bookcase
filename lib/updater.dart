import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'i18n.dart';
import 'widgets/common.dart';

/// Atualização pelo GitHub (só na versão distribuída pelo GitHub/Obtainium).
///
/// O CI compila com --dart-define=STORE=github e BUILD=<número do build>. A versão da
/// Play Store é compilada com STORE=play: lá a loja atualiza o app e nada disto aparece.
/// O app não instala nada sozinho: abre o download do APK no navegador e o Android
/// pergunta se quer instalar por cima.
const kStore = String.fromEnvironment('STORE', defaultValue: 'github');
const kBuild = int.fromEnvironment('BUILD');
const kVersion = String.fromEnvironment('VERSION', defaultValue: '0.3.0');
const _repo = 'Gustavoksbr/rookcase';

/// Só a versão do GitHub, compilada pelo CI (com número de build), procura atualização.
bool get updatesEnabled => kStore == 'github' && kBuild > 0;

String get versionLabel => kBuild > 0 ? '$kVersion (build $kBuild)' : kVersion;

class UpdateInfo {
  UpdateInfo(this.build, this.version, this.apkUrl, this.pageUrl);
  final int build;
  final String version;
  final String apkUrl;
  final String pageUrl;
}

/// Última release publicada (null se não deu para conferir).
Future<UpdateInfo?> latestRelease() async {
  try {
    final r = await http.get(Uri.parse('https://api.github.com/repos/$_repo/releases/latest'),
        headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'Rookcase'}).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body) as Map;
    final tag = '${j['tag_name'] ?? ''}'; // v0.3.0-build.70
    final m = RegExp(r'^v?([\d.]+)-build\.(\d+)$').firstMatch(tag);
    if (m == null) return null;
    final assets = (j['assets'] as List? ?? const []).whereType<Map>();
    final apk = assets.where((a) => '${a['name']}'.endsWith('.apk')).firstOrNull;
    return UpdateInfo(int.parse(m.group(2)!), m.group(1)!, '${apk?['browser_download_url'] ?? j['html_url']}',
        '${j['html_url']}');
  } catch (_) {
    return null;
  }
}

/// Abre o download do APK novo no navegador.
Future<void> downloadUpdate(UpdateInfo u) =>
    launchUrl(Uri.parse(u.apkUrl), mode: LaunchMode.externalApplication);

/// Conferência ao abrir o app: no máximo uma vez por dia, em silêncio; se houver
/// versão nova, mostra um aviso com o botão Atualizar.
Future<void> checkForUpdateQuietly(BuildContext context) async {
  if (!updatesEnabled) return;
  final p = await SharedPreferences.getInstance();
  final now = DateTime.now().millisecondsSinceEpoch;
  if (now - (p.getInt('update.lastCheck') ?? 0) < const Duration(hours: 20).inMilliseconds) return;
  await p.setInt('update.lastCheck', now);
  final u = await latestRelease();
  if (u == null || u.build <= kBuild || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    duration: const Duration(seconds: 12),
    content: Text(tr('Nova versão disponível: build ${u.build}')),
    action: SnackBarAction(label: tr('Atualizar'), onPressed: () => downloadUpdate(u)),
  ));
}

/// "Verificar atualização" nas Configurações.
Future<void> checkForUpdate(BuildContext context) async {
  final u = await withLoading(context, tr('Procurando atualização…'), latestRelease);
  if (!context.mounted) return;
  if (u == null) {
    toast(context, tr('Não deu para conferir agora (sem conexão?).'), important: true);
    return;
  }
  if (u.build <= kBuild) {
    toast(context, tr('Você já tem a versão mais nova.'), important: true);
    return;
  }
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Nova versão disponível')),
      content: Text(tr('Build ${u.build} (você tem o build $kBuild). O download abre no navegador; '
          'depois é só tocar no arquivo e instalar por cima, sem perder nada.')),
      actions: [
        TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              launchUrl(Uri.parse(u.pageUrl), mode: LaunchMode.externalApplication);
            },
            child: Text(tr('Ver novidades'))),
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Depois'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Atualizar'))),
      ],
    ),
  );
  if (go == true) await downloadUpdate(u);
}
