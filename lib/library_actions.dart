import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'chess/move_tree.dart';
import 'chess/pgn_io.dart';
import 'crash_log.dart';
import 'db/library_db.dart';
import 'db/models.dart';
import 'folder_defaults.dart';
import 'lichess_export.dart';
import 'prep/opponents.dart' show sourceFolderOf, deleteGameRemembering;
import 'prep/position_index.dart' show PositionIndexer;
import 'settings.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'i18n.dart';
import 'widgets/site_icon.dart';

final _db = LibraryDb.instance;

/// Cria uma partida vazia na pasta, já com as informações herdadas da pasta.
Future<GameRecord> createGame(int? folderId, {String fen = ''}) async {
  final g = GameRecord(folderId: folderId, startFen: fen, date: pgnDateFrom(DateTime.now()));
  await inheritFromFolder(g, includeRound: true);
  if (fen.isNotEmpty) {
    MoveTree.fromFen(fen); // valida
  }
  await _db.insertGame(g);
  return g;
}

/// Preenche os campos vazios com os padrões da pasta (ver [FolderDefaults]).
Future<void> inheritFromFolder(GameRecord g, {bool includeRound = false}) =>
    applyFolderDefaults(g, includeRound: includeRound);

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
    await inheritFromFolder(rec);
    ids.add(await _db.insertGame(rec));
  }
  if (ids.isNotEmpty) PositionIndexer.instance.catchUp();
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
    toast(context, tr('Nenhuma partida para exportar.'), important: true);
    return;
  }
  final text = await gamesPgnText(games, relativeTo: relativeTo, keepFolders: keepFolders);
  if (!context.mounted) return;
  await sharePgnText(context, text, fileName: fileName);
}

/// Um único texto PGN com todas as partidas (separadas por linha em branco).
/// Com [keepFolders], cada partida leva a subpasta onde está, e o Rookcase recria as
/// pastas ao importar; Lichess e Chess.com ignoram essa etiqueta.
Future<String> gamesPgnText(List<GameRecord> games, {int? relativeTo, bool keepFolders = false}) async {
  final buf = StringBuffer();
  for (final g in games) {
    String? path;
    if (keepFolders) {
      path = await folderPathString(g.folderId, relativeTo: relativeTo);
    }
    buf.writeln(exportPgn(g, folderPath: path).trim());
    buf.writeln();
  }
  return buf.toString();
}

/// Salva as partidas num arquivo .pgn no celular (o Android pergunta onde: Downloads,
/// Drive…). Sem permissões: quem grava é o seletor de arquivos do sistema.
Future<void> downloadGames(BuildContext context, List<GameRecord> games,
    {required String fileName, int? relativeTo, bool keepFolders = false}) async {
  if (games.isEmpty) {
    toast(context, tr('Nenhuma partida para exportar.'), important: true);
    return;
  }
  final text = await gamesPgnText(games, relativeTo: relativeTo, keepFolders: keepFolders);
  final safe = fileName.replaceAll(RegExp(r'[^\w\- ]'), '_').trim();
  try {
    final saved = await FilePicker.saveFile(
      fileName: '${safe.isEmpty ? 'partidas' : safe}.pgn',
      bytes: Uint8List.fromList(utf8.encode(text)),
      dialogTitle: tr('Salvar arquivo PGN'),
    );
    if (saved == null || !context.mounted) return;
    toast(context, tr(games.length == 1 ? 'Partida salva no arquivo.' : '${games.length} partidas salvas no arquivo.'),
        important: true);
  } catch (e, st) {
    if (context.mounted) toast(context, tr('Não consegui salvar: ${friendlyError(e, st)}'), important: true);
  }
}

/// Compartilha um texto PGN como arquivo .pgn (salvar, mandar, abrir em outro app).
Future<void> sharePgnText(BuildContext context, String text, {required String fileName}) async {
  final dir = await getTemporaryDirectory();
  final safe = fileName.replaceAll(RegExp(r'[^\w\- ]'), '_');
  final file = File('${dir.path}/$safe.pgn');
  await file.writeAsString(text);
  await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], subject: fileName));
}

/// Menu de ações de uma partida (toque longo).
Future<void> gameActions(BuildContext context, GameRecord g, VoidCallback onChanged) async {
  final source = await sourceFolderOf(g);
  if (!context.mounted) return;
  final fromSource = source != null;
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    // menus longos (pasta) rolam, em vez de esconder as últimas opções
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(g.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          if (fromSource)
            ListTile(
                leading: const Icon(Icons.content_copy),
                title: Text(tr('Copiar para outra pasta (ex.: prep)')),
                onTap: () => Navigator.pop(ctx, 'copyto'))
          else ...[
            ListTile(
                leading: const Icon(Icons.drive_file_move_outline),
                title: Text(tr('Mover para outra pasta')),
                onTap: () => Navigator.pop(ctx, 'move')),
            ListTile(
                leading: const Icon(Icons.copy_outlined),
                title: Text(tr('Duplicar')),
                onTap: () => Navigator.pop(ctx, 'dup')),
          ],
          ListTile(
              leading: const Icon(Icons.download_outlined),
              title: Text(tr('Baixar arquivo (.pgn)')),
              onTap: () => Navigator.pop(ctx, 'download')),
          ListTile(
              leading: const Icon(Icons.ios_share),
              title: Text(tr('Compartilhar PGN')),
              onTap: () => Navigator.pop(ctx, 'share')),
          ListTile(
              leading: const SiteIcon('lichess'),
              title: Text(tr('Abrir no Lichess (análise)')),
              subtitle: Text(tr('Só a linha principal; fica pública')),
              onTap: () => Navigator.pop(ctx, 'liOpen')),
          ListTile(
              leading: const SiteIcon('lichess'),
              title: Text(tr('Enviar para estudo do Lichess')),
              onTap: () => Navigator.pop(ctx, 'liStudy')),
          ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.loss),
              title: Text(tr('Excluir partida'), style: TextStyle(color: AppColors.loss)),
              subtitle: fromSource ? Text(tr('Não volta quando você atualizar')) : null,
              onTap: () => Navigator.pop(ctx, 'delete')),
        ],
      )),
    ),
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case 'move':
      final choice = await pickFolder(context, title: tr('Mover para…'));
      if (choice == null) return;
      await _db.moveGame(g.id!, choice.id);
      onChanged();
    case 'copyto':
      final choice = await pickFolder(context, title: tr('Copiar para…'));
      if (choice == null) return;
      final copy = g.copy()
        ..id = null
        ..uid = ''
        ..folderId = choice.id
        ..createdAt = DateTime.now().millisecondsSinceEpoch
        ..openedAt = 0;
      await _db.insertGame(copy);
      if (context.mounted) toast(context, tr('Copiada.'));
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
    case 'download':
      await downloadGames(context, [g], fileName: g.title);
    case 'liOpen':
      await openInLichess(context, g);
    case 'liStudy':
      await sendToLichessStudy(context, [g], suggestedName: g.title);
    case 'delete':
      if (await confirm(
          context,
          'Excluir partida?',
          fromSource
              ? '${g.title} será apagada e não volta no próximo Atualizar (dá para restaurar nas ignoradas).'
              : '${g.title} será apagada deste celular.')) {
        await deleteGameRemembering(g);
        onChanged();
      }
  }
}

/// Menu de ações de uma pasta (toque longo).
Future<void> folderActions(BuildContext context, Folder f, VoidCallback onChanged) async {
  final isSource = f.kind == 'source';
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    // menus longos (pasta) rolam, em vez de esconder as últimas opções
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(f.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
          if (!isSource) ...[
            ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(tr('Renomear')),
                onTap: () => Navigator.pop(ctx, 'rename')),
            ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: Text(tr('Mudar cor')),
                onTap: () => Navigator.pop(ctx, 'color')),
            ListTile(
                leading: const Icon(Icons.drive_file_move_outline),
                title: Text(tr('Mover para outra pasta')),
                onTap: () => Navigator.pop(ctx, 'move')),
          ],
          ListTile(
              leading: const Icon(Icons.download_outlined),
              title: Text(tr('Baixar arquivo (.pgn)')),
              subtitle: Text(tr('Todas as partidas, com as subpastas. Abre no Rookcase, no Lichess (estudo) e no Chess.com')),
              onTap: () => Navigator.pop(ctx, 'download')),
          ListTile(
              leading: const Icon(Icons.ios_share),
              title: Text(tr('Compartilhar PGN')),
              onTap: () => Navigator.pop(ctx, 'share')),
          ListTile(
              leading: const SiteIcon('lichess'),
              title: Text(tr('Enviar para estudo do Lichess')),
              subtitle: Text(tr('Cada partida vira um capítulo')),
              onTap: () => Navigator.pop(ctx, 'liStudy')),
          ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.loss),
              title: Text(tr(isSource ? 'Remover esta conta' : 'Excluir pasta'),
                  style: const TextStyle(color: AppColors.loss)),
              onTap: () => Navigator.pop(ctx, 'delete')),
        ],
      )),
    ),
  );
  if (!context.mounted || action == null) return;
  switch (action) {
    case 'rename':
      final name = await askText(context, title: tr('Renomear pasta'), initial: f.name);
      if (name == null || name.isEmpty) return;
      f.name = name;
      await _db.updateFolder(f);
      onChanged();
    case 'color':
      final c = await showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(tr('Cor da pasta')),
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
      final choice = await pickFolder(context, title: tr('Mover "${f.name}" para…'), excludeId: f.id);
      if (choice == null) return;
      if (choice.id != null && await _db.isInside(choice.id!, f.id!)) {
        if (context.mounted) toast(context, tr('Não dá para mover uma pasta para dentro dela mesma.'), important: true);
        return;
      }
      await _db.moveFolder(f.id!, choice.id);
      onChanged();
    case 'share':
      final games = await _db.gamesDeep(f.id!);
      if (!context.mounted) return;
      await shareGames(context, games, fileName: f.name, relativeTo: f.id, keepFolders: true);
    case 'download':
      final games = await _db.gamesDeep(f.id!);
      if (!context.mounted) return;
      await downloadGames(context, games, fileName: f.name, relativeTo: f.id, keepFolders: true);
    case 'liStudy':
      final games = await _db.gamesDeep(f.id!);
      if (!context.mounted) return;
      await sendToLichessStudy(context, games, suggestedName: f.name);
    case 'delete':
      final games = await _db.gamesDeep(f.id!);
      if (!context.mounted) return;
      if (await confirm(
          context,
          isSource ? 'Remover "${f.name}"?' : 'Excluir "${f.name}"?',
          isSource
              ? 'A conta sai deste oponente e as ${games.length} partida(s) baixadas dela são apagadas.'
              : 'A pasta, as subpastas e ${games.length} partida(s) dentro dela serão apagadas deste celular.')) {
        await _db.deleteFolder(f.id!); // as partidas saem junto (cascade)
        onChanged();
      }
  }
}

Future<int?> createFolderDialog(BuildContext context, int? parentId) async {
  final name = await askText(context, title: tr('Nova pasta'), hint: tr('Ex.: Torneio Floripa 2020'), confirm: tr('Criar'));
  if (name == null || name.isEmpty) return null;
  final parent = parentId == null ? null : await _db.folder(parentId);
  final f = Folder(parentId: parentId, name: name, color: parent?.color ?? 0);
  return _db.insertFolder(f);
}
