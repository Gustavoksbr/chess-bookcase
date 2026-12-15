import 'dart:convert';

import '../db/library_db.dart';
import '../db/models.dart';
import 'opponents.dart';
import 'prep_filter.dart';

/// Filtros de ver: recortes das partidas que já estão no celular (o filtro de baixar
/// é outro, o de cada fonte). Ficam no oponente — ou na própria pasta, fora de oponentes —
/// e valem para a árvore, a lista de partidas e as vistas Brancas/Pretas.

class SavedView {
  SavedView(this.name, this.filter);
  final String name;
  final PrepFilter filter;
}

/// Pasta que guarda os filtros: o oponente mais próximo acima (ou a própria pasta).
Future<Folder> viewScope(Folder f) async {
  final path = await LibraryDb.instance.folderPath(f.id);
  for (final x in path.reversed) {
    if (x.isOpponent) return x;
  }
  return f;
}

String _sig(PrepFilter f) => jsonEncode(f.toJson()..remove('color'));

List<SavedView> savedViews(Folder scope) => [
      for (final v in (folderMeta(scope)['views'] as List?) ?? const [])
        if (v is Map) SavedView('${v['name']}', PrepFilter.fromJson(v['filter']))
    ];

/// Filtro ativo agora (inclui a cor escolhida na árvore).
PrepFilter activeFilter(Folder scope) => folderFilter(scope);

/// Nome do filtro salvo igual ao ativo, ou null (sem filtro ou filtro do momento).
String? activeViewName(Folder scope) {
  final a = _sig(activeFilter(scope));
  for (final v in savedViews(scope)) {
    if (_sig(v.filter) == a) return v.name;
  }
  return null;
}

Future<void> applyView(Folder scope, PrepFilter f) async {
  final keepColor = activeFilter(scope).color;
  setFolderFilter(scope, f.copy()..color = keepColor);
  await LibraryDb.instance.updateFolder(scope);
}

Future<void> saveView(Folder scope, String name, PrepFilter f) async {
  final m = folderMeta(scope);
  final list = savedViews(scope).where((v) => v.name != name).toList()..add(SavedView(name, f));
  m['views'] = [
    for (final v in list) {'name': v.name, 'filter': (v.filter.toJson()..remove('color'))}
  ];
  setFolderMeta(scope, m);
  await applyView(scope, f);
}

Future<void> deleteView(Folder scope, String name) async {
  final m = folderMeta(scope);
  m['views'] = [
    for (final v in savedViews(scope))
      if (v.name != name) {'name': v.name, 'filter': (v.filter.toJson()..remove('color'))}
  ];
  setFolderMeta(scope, m);
  await LibraryDb.instance.updateFolder(scope);
}

/// Partidas "dele" para a árvore: num oponente, só as das fontes (sem a Prep e cópias).
Future<List<GameRecord>> treeGames(Folder f, Map<int, Folder> folders, {bool light = false}) async {
  final all = await LibraryDb.instance.gamesDeep(f.id!, light: light);
  if (!f.isOpponent) return all;
  return all.where((g) => folders[g.folderId]?.kind == 'source').toList();
}

/// Aviso quando o filtro de ver pede ritmos que alguma fonte não baixa.
Future<String?> viewConflict(Folder folder, PrepFilter view) async {
  if (view.speeds.isEmpty) return null;
  final sources = folder.kind == 'source'
      ? [folder]
      : folder.isOpponent
          ? await sourcesOf(folder)
          : <Folder>[];
  final notes = <String>[];
  for (final s in sources) {
    final dl = sourceFilter(s).speeds;
    if (dl.isEmpty) continue;
    final missing = view.speeds.difference(dl);
    if (missing.length == view.speeds.length) {
      notes.add('${s.name} não baixa ${missing.join(', ').toLowerCase()}');
    }
  }
  return notes.isEmpty ? null : '${notes.join('; ')}: este filtro fica vazio ali. Ajuste o download na fonte.';
}
