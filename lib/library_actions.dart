import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'chess/move_tree.dart';
import 'chess/pgn_io.dart';
import 'db/library_db.dart';
import 'db/models.dart';
import 'settings.dart';
import 'theme.dart';
import 'widgets/common.dart';

final _db = LibraryDb.instance;

/// Cria uma partida vazia na pasta, já com as informações herdadas da pasta.
Future<GameRecord> createGame(int? folderId, {String fen = ''}) async {
  final g = GameRecord(folderId: folderId, startFen: fen);
  await inheritFromFolder(g);
  if (fen.isNotEmpty) {
    MoveTree.fromFen(fen); // valida
  }
  await _db.insertGame(g);
  return g;
}

/// Preenche torneio, local e ritmo vazios com os dados da pasta (ou das pastas acima).
Future<void> inheritFromFolder(GameRecord g) async {
  final path = await _db.folderPath(g.folderId);
  for (final f in path.reversed) {
    if (g.event.isEmpty && f.event.isNotEmpty) g.event = f.event;
    if (g.site.isEmpty && f.site.isNotEmpty) g.site = f.site;
    if (g.timeInitial.isEmpty && f.timeControl.isNotEmpty) {
      final m = RegExp(r'(\d+)\D+(\d+)').firstMatch(f.timeControl);
      if (m != null) {
        g.timeInitial = m.group(1)!;
        g.timeIncrement = m.group(2)!;
        g.speed = speedFor(int.parse(m.group(1)!) * 60, int.parse(m.group(2)!));
      }
    }
  }
}

/// Importa um texto PGN (uma ou várias partidas) para a pasta.
/// Retorna os ids criados.
Future<List<int>> importPgnText(String text, int? folderId, {List<String> extraNames = const []}) async {
  final myNames = [...splitNames(AppSettings.instance.myNames), ...extraNames];
  final games = parseManyPgn(text);
  final ids = <int>[];
  final folderCache = <String, int?>{};
  // partidas que já estão no destino não entram de novo (retomar importação interrompida)
  final known = await _db.sourceIdsIn(folderId);
  lastImportSkipped = 0;
  for (final pg in games) {
    var target = folderId;
    final sub = (pg.headers[kFolderHeader] ?? '').trim();
    if (sub.isNotEmpty) {
      target = folderCache[sub] ??= await _ensurePath(folderId, sub);
    }
    final rec = recordFromPgn(pg, folderId: target, myNames: myNames);
    if (known.contains(rec.sourceId)) {
      lastImportSkipped++;
      continue;
    }
    known.add(rec.sourceId);
    if (rec.event.isEmpty || rec.site.isEmpty) await inheritFromFolder(rec);
    ids.add(await _db.insertGame(rec));
  }
  return ids;
}

/// Quantas partidas a última importação ignorou por já existirem.
int lastImportSkipped = 0;

Future<int?> _ensurePath(int? base, String path) async {
  var current = base;
  for (final name in path.split('/').map((s) => s.trim()).where((s) => s.isNotEmpty)) {
    current = await _db.ensureFolder(current, name);
  }
  return current;
}

/// Caminho "A/B/C" de uma pasta, relativo a [relativeTo].
Future<String> folderPathString(int? folderId, {int? relativeTo}) async {
  final path = await _db.folderPath(folderId);
  var names = path.map((f) => f.name).toList();
  if (relativeTo != null) {
    final idx = path.indexWhere((f) => f.id == relativeTo);
    names = idx >= 0 ? names.sublist(idx + 1) : names;
  }
  return names.join('/');
}

/// Gera o PGN de várias partidas e abre o menu de compartilhar do Android.
Future<void> shareGames(BuildContext context, List<GameRecord> games,
    {required String fileName, int? relativeTo, bool keepFolders = false}) async {
  if (games.isEmpty) {
    toast(context, 'Nenhuma partida para exportar.', important: true);
    return;
  }
  final buf = StringBuffer();
  for (final g in games) {
    String? path;
    if (keepFolders) {
      path = await folderPathString(g.folderId, relativeTo: relativeTo);
    }
    buf.writeln(exportPgn(g, folderPath: path).trim());
    buf.writeln();
  }
  final dir = await getTemporaryDirectory();
  final safe = fileName.replaceAll(RegExp(r'[^\w\- ]'), '_');
  final file = File('${dir.path}/$safe.pgn');
  await file.writeAsString(buf.toString());
  await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], subject: fileName));
}

/// Menu de ações de uma partida (toque longo).
Future<void> gameActions(BuildContext context, GameRecord g, VoidCallback onChanged) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(g.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          ListTile(
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('Mover para outra pasta'),
              onTap: () => Navigator.pop(ctx, 'move')),
          ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('Duplicar'),
              onTap: () => Navigator.pop(ctx, 'dup')),
          ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('Exportar PGN'),
              onTap: () => Navigator.pop(ctx, 'share')),
          ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.loss),
              title: const Text('Excluir partida', style: TextStyle(color: AppColors.loss)),
              onTap: () => Navigator.pop(ctx, 'delete')),
        ],
      ),
    ),
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case 'move':
      final choice = await pickFolder(context, title: 'Mover para…');
      if (choice == null) return;
      await _db.moveGame(g.id!, choice.id);
      onChanged();
    case 'dup':
      final copy = g.copy()
        ..id = null
        ..uid = ''
        ..createdAt = DateTime.now().millisecondsSinceEpoch
        ..openedAt = 0;
      await _db.insertGame(copy);
      onChanged();
    case 'share':
      await shareGames(context, [g], fileName: g.title);
    case 'delete':
      if (await confirm(context, 'Excluir partida?', '${g.title} será apagada deste celular.')) {
        await _db.deleteGame(g.id!);
        onChanged();
      }
  }
}

/// Menu de ações de uma pasta (toque longo).
Future<void> folderActions(BuildContext context, Folder f, VoidCallback onChanged) async {
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(f.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Renomear'),
              onTap: () => Navigator.pop(ctx, 'rename')),
          ListTile(
              leading: const Icon(Icons.palette_outlined),
              title: const Text('Mudar cor'),
              onTap: () => Navigator.pop(ctx, 'color')),
          ListTile(
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('Mover para outra pasta'),
              onTap: () => Navigator.pop(ctx, 'move')),
          ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('Exportar todas as partidas (PGN)'),
              onTap: () => Navigator.pop(ctx, 'share')),
          ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.loss),
              title: const Text('Excluir pasta', style: TextStyle(color: AppColors.loss)),
              onTap: () => Navigator.pop(ctx, 'delete')),
        ],
      ),
    ),
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case 'rename':
      final name = await askText(context, title: 'Renomear pasta', initial: f.name);
      if (name == null || name.isEmpty) return;
      f.name = name;
      await _db.updateFolder(f);
      onChanged();
    case 'color':
      final c = await showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('Cor da pasta'),
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (var i = 0; i < AppColors.folderColors.length; i++)
                    InkWell(
                      onTap: () => Navigator.pop(ctx, i),
                      customBorder: const CircleBorder(),
                      child: CircleAvatar(
                        radius: 22,
                        backgroundColor: AppColors.folderColors[i],
                        child: f.color == i ? const Icon(Icons.check, color: Colors.white) : null,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
      if (c == null) return;
      f.color = c;
      await _db.updateFolder(f);
      onChanged();
    case 'move':
      final choice = await pickFolder(context, title: 'Mover "${f.name}" para…', excludeId: f.id);
      if (choice == null) return;
      if (choice.id != null && await _db.isInside(choice.id!, f.id!)) {
        if (context.mounted) toast(context, 'Não dá para mover uma pasta para dentro dela mesma.', important: true);
        return;
      }
      await _db.moveFolder(f.id!, choice.id);
      onChanged();
    case 'share':
      final games = await _db.gamesDeep(f.id!);
      if (!context.mounted) return;
      await shareGames(context, games, fileName: f.name, relativeTo: f.id, keepFolders: true);
    case 'delete':
      final games = await _db.gamesDeep(f.id!);
      if (!context.mounted) return;
      if (await confirm(context, 'Excluir "${f.name}"?',
          'A pasta, as subpastas e ${games.length} partida(s) dentro dela serão apagadas deste celular.')) {
        await _db.deleteFolder(f.id!);
        onChanged();
      }
  }
}

Future<int?> createFolderDialog(BuildContext context, int? parentId) async {
  final name = await askText(context, title: 'Nova pasta', hint: 'Ex.: Torneio Floripa 2020', confirm: 'Criar');
  if (name == null || name.isEmpty) return null;
  final parent = parentId == null ? null : await _db.folder(parentId);
  final f = Folder(parentId: parentId, name: name, color: parent?.color ?? 0);
  return _db.insertFolder(f);
}
