import 'dart:convert';

import 'package:dartchess/dartchess.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../library_actions.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'board_editor_screen.dart';
import 'folder_screen.dart';
import 'game_info_screen.dart';
import '../main.dart';
import 'game_screen.dart' show GameMode;
import 'import_online_screen.dart';
import 'opponent_screen.dart';
import '../i18n.dart';
import '../crash_log.dart';

class AddGameScreen extends StatefulWidget {
  const AddGameScreen({super.key, required this.folderId});
  final int? folderId;

  @override
  State<AddGameScreen> createState() => _AddGameScreenState();
}

class _AddGameScreenState extends State<AddGameScreen> {
  final _pgn = TextEditingController();
  String _folderName = 'Biblioteca';
  int _recognized = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    LibraryDb.instance.folderName(widget.folderId).then((n) {
      if (n != null && mounted) setState(() => _folderName = n);
    });
  }

  void _onPgnChanged(String text) {
    var n = 0;
    try {
      n = parseManyPgn(text).length;
    } catch (_) {}
    setState(() => _recognized = n);
  }

  Future<void> _openNewGame({String fen = ''}) async {
    final g = await createGame(widget.folderId, fen: fen);
    if (!mounted) return;
    HomeShell.openGame(context, g.id!, mode: GameMode.edit);
    Navigator.of(context).pop();
  }

  Future<void> _fromFen() async {
    final fen = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => BoardEditorScreen(confirmLabel: tr('Criar partida'))));
    if (fen == null || fen.isEmpty) return;
    await _openNewGame(fen: fen);
  }

  Future<void> _importFile() async {
    final file = await FilePicker.pickFile(type: FileType.any);
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final text = await const Utf8Decoder(allowMalformed: true).bind(file.readAsByteStream()).join();
      // várias partidas: oferece criar uma pasta com o nome do arquivo (ex.: estudo do Lichess)
      final n = parseManyPgn(text).length;
      int? target = widget.folderId;
      if (n > 1 && mounted) {
        final suggested = file.name.replaceAll(RegExp(r'\.pgn$', caseSensitive: false), '').replaceAll('_', ' ').trim();
        final choice = await _askTarget(n, suggested);
        if (choice == null) return;
        if (choice.isNotEmpty) target = await LibraryDb.instance.insertFolder(Folder(name: choice, parentId: widget.folderId));
      }
      await _import(text, folderId: target);
    } catch (e, st) {
      if (mounted) toast(context, tr('Não consegui ler o arquivo: ${friendlyError(e, st)}'), important: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Onde pôr as N partidas do arquivo: '' = aqui; nome = numa pasta nova; null = cancelou.
  Future<String?> _askTarget(int n, String suggested) {
    final name = TextEditingController(text: suggested);
    var newFolder = true;
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(tr('Importar $n partidas')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: newFolder,
                onChanged: (v) => set(() => newFolder = v ?? true),
                title: Text(tr('Criar uma pasta para elas')),
                subtitle: Text(tr(newFolder ? 'Dentro de "$_folderName"' : 'Ficam direto em "$_folderName"')),
              ),
              if (newFolder)
                TextField(controller: name, decoration: InputDecoration(labelText: tr('Nome da pasta'))),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancelar'))),
            FilledButton(
              onPressed: () {
                final v = name.text.trim();
                Navigator.pop(ctx, newFolder ? (v.isEmpty ? tr('Importadas') : v) : '');
              },
              child: Text(tr('Importar')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _import(String text, {int? folderId}) async {
    final ids = await importPgnText(text, folderId ?? widget.folderId);
    if (!mounted) return;
    if (ids.isEmpty) {
      toast(context,
          tr(lastImportSkipped > 0 ? 'Essas partidas já estavam salvas aqui.' : 'Nenhuma partida reconhecida nesse PGN.'),
          important: true);
      return;
    }
    if (ids.length == 1) {
      final nav = Navigator.of(context);
      final g = await LibraryDb.instance.game(ids.first);
      if (g == null) return;
      await nav.pushReplacement(MaterialPageRoute(
        builder: (_) => GameInfoScreen(game: g, openGameAfter: true),
      ));
    } else {
      toast(context, tr('${ids.length} importadas${lastImportSkipped > 0 ? ' · $lastImportSkipped já existiam' : ''}.'), important: true);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Adicionar em'),
                style: TextStyle(fontSize: 11, color: AppColors.textMuted, fontWeight: FontWeight.w400)),
            Text(_folderName),
          ],
        ),
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(0, 16, 0, 32),
          children: [
            _option(Icons.grid_on, 'Nova partida no tabuleiro', 'Digite os lances jogando no tabuleiro',
                () => _openNewGame()),
            _option(Icons.file_open_outlined, 'Importar arquivo .pgn',
                'Um arquivo com várias partidas vira várias entradas', _importFile),
            _option(Icons.cloud_download_outlined, 'Importar do Chess.com ou Lichess',
                'Coleções da biblioteca, estudos, partidas ou usuário', () async {
              final nav = Navigator.of(context);
              final done = await nav.push<Object>(
                  MaterialPageRoute(builder: (_) => ImportOnlineScreen(folderId: widget.folderId)));
              if (!mounted || done == null) return;
              if (done is int) {
                await nav.pushReplacement(MaterialPageRoute(builder: (_) => FolderScreen(folderId: done)));
              } else {
                nav.pop();
              }
            }),
            _option(Icons.track_changes, 'Preparar contra oponente',
                'Baixa as partidas dele do Chess.com/Lichess e monta a árvore', () async {
              final nav = Navigator.of(context);
              final id = await nav.push<Object>(
                  MaterialPageRoute(builder: (_) => OpponentScreen(parentId: widget.folderId)));
              if (!mounted || id is! int) return;
              await nav.pushReplacement(MaterialPageRoute(builder: (_) => FolderScreen(folderId: id)));
            }, color: AppColors.loss),
            _option(Icons.my_location_outlined, 'A partir de uma posição', 'Monte no tabuleiro ou cole um FEN', _fromFen),
            const SizedBox(height: 6),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.content_paste, color: AppColors.accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(tr('Colar PGN'),
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.textStrong)),
                      ),
                      OutlinedButton(
                        onPressed: () async {
                          final data = await Clipboard.getData(Clipboard.kTextPlain);
                          final t = data?.text ?? '';
                          _pgn.text = t;
                          _onPgnChanged(t);
                        },
                        child: Text(tr('Da área de transferência'), style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _pgn,
                    onChanged: _onPgnChanged,
                    minLines: 7,
                    maxLines: 12,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                    decoration: InputDecoration(
                      hintText: tr('[White "Você"]\n[Black "…"]\n\n1. e4 e5 2. Nf3 …'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_pgn.text.trim().isNotEmpty)
                    Row(
                      children: [
                        Icon(_recognized > 0 ? Icons.check : Icons.error_outline,
                            size: 16, color: _recognized > 0 ? AppColors.good : AppColors.loss),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            tr(_recognized == 0
                                ? 'Nenhuma partida reconhecida'
                                : _recognized == 1
                                    ? '1 partida reconhecida · cabeçalhos preenchidos automaticamente'
                                    : '$_recognized partidas reconhecidas'),
                            style: TextStyle(
                                fontSize: 12, color: _recognized > 0 ? AppColors.good : AppColors.loss),
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  FilledButton(
                    onPressed: _recognized == 0 ? null : () => _import(_pgn.text),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                    child: Text(tr(_recognized > 1 ? 'Importar $_recognized partidas' : 'Importar e revisar informações')),
                  ),
                ],
              ),
            ),
            if (_busy) const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator()),
          ],
        ),
      ),
    );
  }

  Widget _option(IconData icon, String title, String subtitle, VoidCallback onTap, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
            side: const BorderSide(color: AppColors.border), borderRadius: BorderRadius.circular(6)),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon, color: color ?? AppColors.accent),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr(title),
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.textStrong)),
                      const SizedBox(height: 2),
                      Text(tr(subtitle), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
