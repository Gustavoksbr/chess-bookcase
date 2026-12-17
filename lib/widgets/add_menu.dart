import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess/pgn_io.dart';
import '../crash_log.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../i18n.dart';
import 'site_icon.dart';
import '../library_actions.dart';
import '../main.dart';
import '../screens/board_editor_screen.dart';
import '../screens/game_info_screen.dart';
import '../screens/game_screen.dart' show GameMode;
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
          crossAxisAlignment: CrossAxisAlignment.start,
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
    await _gameMenu(context, folderId);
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
            _itemW(ctx, 'online', const _SiteDuo(), 'Importar estudo ou coleção',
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

Future<void> _gameMenu(BuildContext context, int? folderId) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _item(ctx, 'board', Icons.grid_on, 'Nova partida no tabuleiro', 'Digite os lances jogando no tabuleiro'),
            _item(ctx, 'paste', Icons.content_paste, 'Colar PGN', 'Uma ou várias partidas copiadas de um site ou mensagem'),
            _item(ctx, 'file', Icons.file_open_outlined, 'Importar arquivo .pgn', 'As partidas do arquivo entram nesta pasta'),
            _itemW(ctx, 'online', const _SiteDuo(), 'Importar do Lichess ou Chess.com',
                'Partida, estudo, coleção ou últimas partidas de um usuário'),
            _item(ctx, 'fen', Icons.my_location_outlined, 'A partir de uma posição', 'Monte no tabuleiro ou cole um FEN'),
          ],
        ),
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  final nav = Navigator.of(context);
  Future<void> openNew({String fen = ''}) async {
    final g = await createGame(folderId, fen: fen);
    if (context.mounted) HomeShell.openGame(context, g.id!, mode: GameMode.edit);
  }

  switch (action) {
    case 'board':
      await openNew();
    case 'fen':
      final fen = await nav.push<String>(
          MaterialPageRoute(builder: (_) => BoardEditorScreen(confirmLabel: tr('Criar partida'))));
      if (fen != null && fen.isNotEmpty) await openNew(fen: fen);
    case 'online':
      await nav.push<Object>(
          MaterialPageRoute(builder: (_) => ImportOnlineScreen(folderId: folderId, newFolder: false)));
    case 'paste':
      final clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (!context.mounted) return;
      final text = await askText(context,
          title: tr('Colar PGN'),
          initial: clip.contains('1.') ? clip : '',
          hint: '[White "…"]\n[Black "…"]\n\n1. e4 e5 2. Nf3 …',
          maxLines: 10,
          confirm: 'Importar');
      if (text == null || text.isEmpty || !context.mounted) return;
      await _importText(context, text, folderId);
    case 'file':
      final file = await FilePicker.pickFile(type: FileType.any);
      if (file == null || !context.mounted) return;
      try {
        final text = await const Utf8Decoder(allowMalformed: true).bind(file.readAsByteStream()).join();
        if (context.mounted) await _importText(context, text, folderId);
      } catch (e, st) {
        if (context.mounted) toast(context, tr('Não consegui ler o arquivo: ${friendlyError(e, st)}'), important: true);
      }
  }
}

/// Importa o PGN na pasta: uma partida abre as informações dela; várias, só avisa.
Future<void> _importText(BuildContext context, String text, int? folderId) async {
  final ids = await withLoading(context, tr('Importando…'), () => importPgnText(text, folderId)) ?? const <int>[];
  if (!context.mounted) return;
  if (ids.isEmpty) {
    toast(context,
        tr(lastImportSkipped > 0 ? 'Essas partidas já estavam salvas aqui.' : 'Nenhuma partida reconhecida nesse PGN.'),
        important: true);
    return;
  }
  if (ids.length == 1) {
    final g = await LibraryDb.instance.game(ids.first);
    if (g != null && context.mounted) {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GameInfoScreen(game: g, openGameAfter: true)));
    }
    return;
  }
  toast(context, tr('${ids.length} importadas${lastImportSkipped > 0 ? ' · $lastImportSkipped já existiam' : ''}.'),
      important: true);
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

Widget _itemW(BuildContext ctx, String value, Widget leading, String title, String subtitle) => ListTile(
      leading: leading,
      title: Text(tr(title)),
      subtitle: Text(tr(subtitle)),
      onTap: () => Navigator.pop(ctx, value),
    );

/// Os ícones do Lichess e do Chess.com juntos, para opções que servem aos dois sites.
class _SiteDuo extends StatelessWidget {
  const _SiteDuo();

  @override
  Widget build(BuildContext context) => const SizedBox(
        width: 30,
        height: 30,
        child: Stack(children: [
          Positioned(left: 0, top: 0, child: SiteIcon('lichess', size: 19)),
          Positioned(right: 0, bottom: 0, child: SiteIcon('chesscom', size: 19)),
        ]),
      );
}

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
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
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
