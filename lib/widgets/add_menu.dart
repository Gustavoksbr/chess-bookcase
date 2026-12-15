import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../chess/pgn_io.dart';
import '../crash_log.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../i18n.dart';
import '../library_actions.dart';
import '../screens/add_game_screen.dart';
import '../screens/folder_screen.dart';
import '../screens/import_online_screen.dart';
import '../screens/opponent_screen.dart';
import '../theme.dart';
import 'common.dart';

/// O "+" da biblioteca e das pastas: primeiro Pasta ou Partida, depois as opções de cada.
Future<void> showAddMenu(BuildContext context, int? folderId) async {
  final kind = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Row(
          children: [
            Expanded(child: _BigChoice(Icons.create_new_folder_outlined, tr('Pasta'), () => Navigator.pop(ctx, 'folder'))),
            const SizedBox(width: 12),
            Expanded(child: _BigChoice(Icons.grid_on, tr('Partida'), () => Navigator.pop(ctx, 'game'))),
          ],
        ),
      ),
    ),
  );
  if (kind == null || !context.mounted) return;
  if (kind == 'game') {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => AddGameScreen(folderId: folderId)));
    return;
  }
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _item(ctx, 'new', Icons.create_new_folder_outlined, 'Nova pasta', 'Vazia, para organizar partidas e subpastas'),
            _item(ctx, 'opponent', Icons.track_changes, 'Preparar contra oponente',
                'Baixa as partidas dele do Chess.com/Lichess e monta a árvore',
                color: AppColors.loss),
            _item(ctx, 'online', Icons.cloud_download_outlined, 'Importar estudo ou coleção',
                'Estudo do Lichess ou coleção do Chess.com, numa pasta nova'),
            _item(ctx, 'file', Icons.file_open_outlined, 'Importar arquivo .pgn',
                'Cria uma pasta com o nome do arquivo e põe as partidas nela'),
          ],
        ),
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  final nav = Navigator.of(context);
  void open(int id) => nav.push(MaterialPageRoute(builder: (_) => FolderScreen(folderId: id)));
  switch (action) {
    case 'new':
      final id = await createFolderDialog(context, folderId);
      if (id != null) open(id);
    case 'opponent':
      final id = await nav.push<Object>(MaterialPageRoute(builder: (_) => OpponentScreen(parentId: folderId)));
      if (id is int) open(id);
    case 'online':
      final r = await nav.push<Object>(MaterialPageRoute(builder: (_) => ImportOnlineScreen(folderId: folderId)));
      if (r is int) open(r);
    case 'file':
      final id = await importFileAsFolder(context, folderId);
      if (id != null) open(id);
  }
}

/// Escolhe um .pgn e importa tudo numa pasta nova com o nome do arquivo.
Future<int?> importFileAsFolder(BuildContext context, int? parentId) async {
  final file = await FilePicker.pickFile(type: FileType.any);
  if (file == null || !context.mounted) return null;
  try {
    final text = await const Utf8Decoder(allowMalformed: true).bind(file.readAsByteStream()).join();
    final n = parseManyPgn(text).length;
    if (!context.mounted) return null;
    if (n == 0) {
      toast(context, tr('Nenhuma partida reconhecida nesse PGN.'), important: true);
      return null;
    }
    final suggested = file.name.replaceAll(RegExp(r'\.pgn$', caseSensitive: false), '').replaceAll('_', ' ').trim();
    final name = await askText(context,
        title: tr('Importar $n partidas'), hint: tr('Nome da pasta'), initial: suggested, confirm: 'Importar');
    if (name == null || !context.mounted) return null;
    final id = await LibraryDb.instance
        .insertFolder(Folder(name: name.isEmpty ? tr('Importadas') : name, parentId: parentId));
    if (!context.mounted) return id;
    final ids = await withLoading(context, tr('Importando…'), () => importPgnText(text, id));
    if (context.mounted) toast(context, tr('${ids?.length ?? 0} importadas.'), important: true);
    return id;
  } catch (e, st) {
    if (context.mounted) toast(context, tr('Não consegui ler o arquivo: ${friendlyError(e, st)}'), important: true);
    return null;
  }
}

Widget _item(BuildContext ctx, String value, IconData icon, String title, String subtitle, {Color? color}) => ListTile(
      leading: Icon(icon, color: color ?? AppColors.accent),
      title: Text(tr(title)),
      subtitle: Text(tr(subtitle)),
      onTap: () => Navigator.pop(ctx, value),
    );

class _BigChoice extends StatelessWidget {
  const _BigChoice(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
            side: const BorderSide(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Column(
              children: [
                Icon(icon, size: 34, color: AppColors.accent),
                const SizedBox(height: 8),
                Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
              ],
            ),
          ),
        ),
      );
}
