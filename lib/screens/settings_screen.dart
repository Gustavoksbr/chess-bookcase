import 'dart:convert';

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show PieceKind;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../crash_log.dart';
import '../db/library_db.dart';
import '../library_actions.dart';
import '../lichess_export.dart';
import '../report.dart';
import '../updater.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'engine_settings_screen.dart';
import '../i18n.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final s = AppSettings.instance;

  @override
  void initState() {
    super.initState();
    s.addListener(_refresh);
  }

  @override
  void dispose() {
    s.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _report() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                  tr('Vai junto um resumo do aparelho e do app (versão, Android, modelo, quantidade de partidas, '
                      'últimos erros). Nenhuma partida, nome ou conta. Você vê tudo antes de enviar.'),
                  style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
            ),
            ListTile(
              leading: const Icon(Icons.email_outlined),
              title: Text(tr('Por e-mail')),
              subtitle: const Text(reportEmail),
              onTap: () => Navigator.pop(ctx, 'email'),
            ),
            ListTile(
              leading: const Icon(Icons.code),
              title: Text(tr('No GitHub (issue pública)')),
              subtitle: Text(tr('Precisa de conta no GitHub')),
              onTap: () => Navigator.pop(ctx, 'github'),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file),
              title: Text(tr('Enviar o relatório completo (arquivo)')),
              subtitle: Text(tr('Todos os erros com os detalhes técnicos, por onde você quiser')),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'email':
        await reportByEmail(context);
      case 'github':
        await reportOnGitHub(context);
      case 'file':
        final f = await CrashLog.file();
        if (!mounted) return;
        if (f == null) {
          toast(context, tr('Nenhum erro registrado.'), important: true);
          return;
        }
        await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], subject: 'Erros do Rookcase', text: reportEmail));
    }
  }

  Future<void> _exportAll({bool download = false}) async {
    final games = await LibraryDb.instance.allGames();
    if (!mounted) return;
    final d = DateTime.now();
    final name = 'rookcase-backup-${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    if (download) {
      await downloadGames(context, games, fileName: name, keepFolders: true);
    } else {
      await shareGames(context, games, fileName: name, keepFolders: true);
    }
  }

  Future<void> _importBackup() async {
    final file = await FilePicker.pickFile(type: FileType.any);
    if (file == null) return;
    try {
      final text = await const Utf8Decoder(allowMalformed: true).bind(file.readAsByteStream()).join();
      final ids = await importPgnText(text, null);
      if (mounted) toast(context, tr('${ids.length} importada(s)${lastImportSkipped > 0 ? ' · $lastImportSkipped já existiam' : ''}, com as pastas.'), important: true);
    } catch (e) {
      if (mounted) toast(context, tr('Não consegui importar: ${friendlyError(e)}'), important: true);
    }
  }

  Future<void> _pickPieces() async {
    final chosen = await showModalBottomSheet<PieceSet>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final p in PieceSet.values)
                ListTile(
                  leading: SizedBox(
                    width: 36,
                    height: 36,
                    child: Image(image: p.assets[PieceKind.whiteKnight]!),
                  ),
                  title: Text(tr(p.label)),
                  trailing: p == s.pieceSet ? const Icon(Icons.check, color: AppColors.accent) : null,
                  onTap: () => Navigator.pop(ctx, p),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    ChessgroundImages.instance.clear();
    await ChessgroundImages.instance.loadAll(chosen.assets, devicePixelRatio: MediaQuery.of(context).devicePixelRatio);
    s.pieceSet = chosen;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Ajustes'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SectionHeader(tr('Análise')),
          ListTile(
            leading: const Icon(Icons.memory),
            title: Text(tr('Motor de análise (Stockfish)')),
            subtitle: Text(tr(s.engineEnabled
                ? '${s.engineFlavor == EngineFlavor.full ? 'Rede completa' : 'Lite'} · ${s.multiPv} linha(s) · ${s.threads} thread(s)'
                : 'Desligado')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EngineSettingsScreen())),
          ),
          SectionHeader(tr('Tabuleiro')),
          ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: Text(tr('Peças')),
            subtitle: Text(tr(s.pieceSet.label)),
            onTap: _pickPieces,
          ),
          ListTile(
            leading: const Icon(Icons.grid_view),
            title: Text(tr('Cores do tabuleiro')),
            subtitle: Text(tr(s.boardThemeName)),
            onTap: () async {
              final name = await showDialog<String>(
                context: context,
                builder: (ctx) => SimpleDialog(
                  title: Text(tr('Cores do tabuleiro')),
                  children: [
                    for (final e in AppSettings.boardThemes.entries)
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, e.key),
                        child: Row(
                          children: [
                            Container(width: 18, height: 18, color: e.value.lightSquare),
                            Container(width: 18, height: 18, color: e.value.darkSquare),
                            const SizedBox(width: 12),
                            Text(tr(e.key)),
                            if (e.key == s.boardThemeName) ...[
                              const Spacer(),
                              const Icon(Icons.check, color: AppColors.accent),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              );
              if (name != null) s.boardThemeName = name;
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.abc),
            title: Text(tr('Mostrar coordenadas')),
            value: s.showCoordinates,
            onChanged: (v) => s.showCoordinates = v,
          ),
          SectionHeader(tr('Comportamento')),
          SwitchListTile(
            secondary: const Icon(Icons.help_outline),
            title: Text(tr('Confirmar antes de descartar análises')),
            subtitle: Text(tr('Ao fechar um tabuleiro ou voltar de Analisar para Editar')),
            value: s.confirmDiscard,
            onChanged: (v) => s.confirmDiscard = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_none),
            title: Text(tr('Avisos rápidos')),
            subtitle: Text(tr('"PGN copiado", "Nova variante"… (erros sempre aparecem)')),
            value: s.showNotices,
            onChanged: (v) => s.showNotices = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.touch_app_outlined),
            title: Text(tr('Dicas ao segurar os botões')),
            subtitle: Text(tr('Mostra o nome do botão ao segurar o dedo nele')),
            value: s.showTooltips,
            onChanged: (v) => s.showTooltips = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.person_outline),
            title: Text(tr('Nomes e rating junto ao tabuleiro')),
            subtitle: Text(tr('Desligue para sobrar mais espaço em telas pequenas')),
            value: s.showPlayerNames,
            onChanged: (v) => s.showPlayerNames = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.balance_outlined),
            title: Text(tr('Contador de material')),
            subtitle: Text(tr('Peças capturadas a mais e a vantagem (+3)')),
            value: s.showMaterial,
            onChanged: (v) => s.showMaterial = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.timer_outlined),
            title: Text(tr('Relógio das partidas')),
            subtitle: Text(tr('Tempo restante em cada lance, quando a partida tem (Chess.com, Lichess)')),
            value: s.showClocks,
            onChanged: (v) => s.showClocks = v,
          ),
          SectionHeader(tr('Biblioteca')),
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(tr('Seus nomes nas partidas')),
            subtitle: Text(tr(s.myNames.isEmpty
                ? 'Para marcar sua cor e calcular placares ao importar'
                : s.myNames)),
            onTap: () async {
              final v = await askText(context,
                  title: tr('Seus nomes (separados por vírgula)'),
                  initial: s.myNames,
                  hint: tr('Ex.: Ana Souza, anasouza'));
              if (v != null) s.myNames = v;
            },
          ),
          SectionHeader(tr('Idioma')),
          ListTile(
            leading: const Icon(Icons.translate),
            title: Text(kLanguages[appLang] ?? appLang),
            subtitle: Text(tr('Português ou inglês')),
            onTap: () async {
              final v = await showDialog<String>(
                context: context,
                builder: (ctx) => SimpleDialog(
                  title: Text(tr('Idioma')),
                  children: [
                    for (final e in kLanguages.entries)
                      SimpleDialogOption(onPressed: () => Navigator.pop(ctx, e.key), child: Text(e.value)),
                  ],
                ),
              );
              if (v == null || v == appLang) return;
              setLang(v);
              AppSettings.instance.lang = v;
            },
          ),
          SectionHeader(tr('Conta do Lichess')),
          ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(tr(LichessAccount.instance.connected
                ? 'Conectado como ${LichessAccount.instance.user}'
                : 'Não conectado')),
            subtitle: Text(tr('Para enviar partidas e pastas para estudos do Lichess')),
            trailing: TextButton(
              onPressed: () async {
                if (LichessAccount.instance.connected) {
                  await LichessAccount.instance.logout();
                } else {
                  await ensureLichessLogin(context);
                }
                if (mounted) setState(() {});
              },
              child: Text(tr(LichessAccount.instance.connected ? 'Desconectar' : 'Conectar')),
            ),
          ),
          SectionHeader(tr('Backup')),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(tr('Baixar backup (.pgn)')),
            subtitle: Text(tr('Um arquivo com todas as partidas e as pastas, salvo no celular')),
            onTap: () => _exportAll(download: true),
          ),
          ListTile(
            leading: const Icon(Icons.ios_share),
            title: Text(tr('Compartilhar backup')),
            subtitle: Text(tr('Mandar para o Drive, e-mail, WhatsApp…')),
            onTap: _exportAll,
          ),
          ListTile(
            leading: const Icon(Icons.file_open_outlined),
            title: Text(tr('Importar backup ou arquivo .pgn')),
            subtitle: Text(tr('Recria as pastas de um backup do Rookcase (ou do Chess Bookcase)')),
            onTap: _importBackup,
          ),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: Text(tr('Relatar um problema')),
            subtitle: Text(tr('Se o app fechou sozinho, deu erro ou algo não funciona como deveria')),
            onTap: _report,
          ),
          SectionHeader(tr('Sobre')),
          ListTile(
            leading: const Icon(Icons.code),
            title: Text(tr('Código-fonte (GitHub)')),
            subtitle: Text(tr('Software livre: veja, sugira ou contribua')),
            onTap: () => launchUrl(Uri.parse(repoUrl), mode: LaunchMode.externalApplication),
          ),
          ListTile(
            leading: const Icon(Icons.shop_outlined),
            title: Text(tr('Rookcase na Play Store')),
            subtitle: Text(tr(kStore == 'play'
                ? 'Avalie o app ou compartilhe com outros enxadristas'
                : 'O mesmo app, com atualizações pela loja (trocar de uma para a outra exige reinstalar)')),
            onTap: () => launchUrl(Uri.parse(playStoreUrl), mode: LaunchMode.externalApplication),
          ),
          if (updatesEnabled)
            ListTile(
              leading: const Icon(Icons.system_update_outlined),
              title: Text(tr('Verificar atualização')),
              subtitle: Text(tr('Você tem a versão $versionLabel')),
              onTap: () => checkForUpdate(context),
            ),
          ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Rookcase $versionLabel'),
            subtitle: Text(
              tr('Software livre (GPL-3.0). Usa o tabuleiro e a lógica de xadrez do Lichess '
              '(chessground, dartchess), o Stockfish e a base de aberturas do Lichess.'),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(tr('Licenças')),
            onTap: () => showLicensePage(context: context, applicationName: 'Rookcase'),
          ),
        ],
      ),
    );
  }
}
