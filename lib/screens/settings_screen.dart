import 'dart:convert';

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' show PieceKind;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../crash_log.dart';
import '../db/library_db.dart';
import '../library_actions.dart';
import '../lichess_export.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'engine_settings_screen.dart';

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

  Future<void> _exportAll() async {
    final games = await LibraryDb.instance.allGames();
    if (!mounted) return;
    await shareGames(context, games, fileName: 'chess-bookcase-backup', keepFolders: true);
  }

  Future<void> _importBackup() async {
    final file = await FilePicker.pickFile(type: FileType.any);
    if (file == null) return;
    try {
      final text = await const Utf8Decoder(allowMalformed: true).bind(file.readAsByteStream()).join();
      final ids = await importPgnText(text, null);
      if (mounted) toast(context, '${ids.length} importada(s)${lastImportSkipped > 0 ? ' · $lastImportSkipped já existiam' : ''}, com as pastas.', important: true);
    } catch (e) {
      if (mounted) toast(context, 'Não consegui importar: $e', important: true);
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
                  title: Text(p.label),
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
      appBar: AppBar(title: const Text('Ajustes')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const SectionHeader('Análise'),
          ListTile(
            leading: const Icon(Icons.memory),
            title: const Text('Motor de análise (Stockfish)'),
            subtitle: Text(s.engineEnabled
                ? '${s.engineFlavor == EngineFlavor.full ? 'Rede completa' : 'Lite'} · ${s.multiPv} linha(s) · ${s.threads} thread(s)'
                : 'Desligado'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EngineSettingsScreen())),
          ),
          const SectionHeader('Tabuleiro'),
          ListTile(
            leading: const Icon(Icons.extension_outlined),
            title: const Text('Peças'),
            subtitle: Text(s.pieceSet.label),
            onTap: _pickPieces,
          ),
          ListTile(
            leading: const Icon(Icons.grid_view),
            title: const Text('Cores do tabuleiro'),
            subtitle: Text(s.boardThemeName),
            onTap: () async {
              final name = await showDialog<String>(
                context: context,
                builder: (ctx) => SimpleDialog(
                  title: const Text('Cores do tabuleiro'),
                  children: [
                    for (final e in AppSettings.boardThemes.entries)
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, e.key),
                        child: Row(
                          children: [
                            Container(width: 18, height: 18, color: e.value.lightSquare),
                            Container(width: 18, height: 18, color: e.value.darkSquare),
                            const SizedBox(width: 12),
                            Text(e.key),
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
            title: const Text('Mostrar coordenadas'),
            value: s.showCoordinates,
            onChanged: (v) => s.showCoordinates = v,
          ),
          const SectionHeader('Comportamento'),
          SwitchListTile(
            secondary: const Icon(Icons.help_outline),
            title: const Text('Confirmar antes de descartar análises'),
            subtitle: const Text('Ao fechar um tabuleiro ou voltar de Analisar para Editar'),
            value: s.confirmDiscard,
            onChanged: (v) => s.confirmDiscard = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_none),
            title: const Text('Avisos rápidos'),
            subtitle: const Text('"PGN copiado", "Nova variante"… (erros sempre aparecem)'),
            value: s.showNotices,
            onChanged: (v) => s.showNotices = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.touch_app_outlined),
            title: const Text('Dicas ao segurar os botões'),
            subtitle: const Text('Mostra o nome do botão ao segurar o dedo nele'),
            value: s.showTooltips,
            onChanged: (v) => s.showTooltips = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.person_outline),
            title: const Text('Nomes e rating junto ao tabuleiro'),
            subtitle: const Text('Desligue para sobrar mais espaço em telas pequenas'),
            value: s.showPlayerNames,
            onChanged: (v) => s.showPlayerNames = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.balance_outlined),
            title: const Text('Contador de material'),
            subtitle: const Text('Peças capturadas a mais e a vantagem (+3)'),
            value: s.showMaterial,
            onChanged: (v) => s.showMaterial = v,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.timer_outlined),
            title: const Text('Relógio das partidas'),
            subtitle: const Text('Tempo restante em cada lance, quando a partida tem (Chess.com, Lichess)'),
            value: s.showClocks,
            onChanged: (v) => s.showClocks = v,
          ),
          const SectionHeader('Biblioteca'),
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: const Text('Seus nomes nas partidas'),
            subtitle: Text(s.myNames.isEmpty
                ? 'Para marcar sua cor e calcular placares ao importar'
                : s.myNames),
            onTap: () async {
              final v = await askText(context,
                  title: 'Seus nomes (separados por vírgula)',
                  initial: s.myNames,
                  hint: 'Ex.: Ana Souza, anasouza');
              if (v != null) s.myNames = v;
            },
          ),
          const SectionHeader('Conta do Lichess'),
          ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(LichessAccount.instance.connected
                ? 'Conectado como ${LichessAccount.instance.user}'
                : 'Não conectado'),
            subtitle: const Text('Para enviar partidas e pastas para estudos do Lichess'),
            trailing: TextButton(
              onPressed: () async {
                if (LichessAccount.instance.connected) {
                  await LichessAccount.instance.logout();
                } else {
                  await ensureLichessLogin(context);
                }
                if (mounted) setState(() {});
              },
              child: Text(LichessAccount.instance.connected ? 'Desconectar' : 'Conectar'),
            ),
          ),
          const SectionHeader('Backup'),
          ListTile(
            leading: const Icon(Icons.ios_share),
            title: const Text('Exportar toda a biblioteca'),
            subtitle: const Text('Um arquivo .pgn com todas as partidas e as pastas'),
            onTap: _exportAll,
          ),
          ListTile(
            leading: const Icon(Icons.file_open_outlined),
            title: const Text('Importar backup ou arquivo .pgn'),
            subtitle: const Text('Recria as pastas de um backup do Chess Bookcase'),
            onTap: _importBackup,
          ),
          ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Enviar relatório de erros'),
            subtitle: const Text('Se o app fechou sozinho ou algo deu errado'),
            onTap: () async {
              final f = await CrashLog.file();
              if (!context.mounted) return;
              if (f == null) {
                toast(context, 'Nenhum erro registrado.', important: true);
                return;
              }
              await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], subject: 'Erros do Chess Bookcase'));
            },
          ),
          const SectionHeader('Sobre'),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('Chess Bookcase'),
            subtitle: Text(
              'Software livre (GPL-3.0). Usa o tabuleiro e a lógica de xadrez do Lichess '
              '(chessground, dartchess), o Stockfish e a base de aberturas do Lichess.',
            ),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Licenças'),
            onTap: () => showLicensePage(context: context, applicationName: 'Chess Bookcase'),
          ),
        ],
      ),
    );
  }
}
