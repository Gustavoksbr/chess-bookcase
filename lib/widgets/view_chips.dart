import 'package:flutter/material.dart';

import '../db/library_db.dart';
import '../db/models.dart';
import '../prep/filter_sheet.dart';
import '../prep/opponents.dart' show colorOfGame;
import '../prep/position_index.dart' show PositionIndexer;
import '../prep/prep_filter.dart';
import '../prep/views.dart';
import '../theme.dart';
import 'common.dart';
import '../i18n.dart';

/// Linha de chips: Tudo · filtros salvos · filtro do momento (tracejado) · Filtrar.
class ViewChips extends StatelessWidget {
  const ViewChips({super.key, required this.scope, required this.from, required this.onChanged});

  /// Onde os filtros ficam guardados (o oponente, ou a própria pasta).
  final Folder scope;

  /// Pasta de onde sairiam as partidas copiadas ("Copiar para subpasta").
  final Folder from;
  final VoidCallback onChanged;

  Future<void> _edit(BuildContext context) async {
    final r = await editViewFilter(context, activeFilter(scope));
    if (r == null || !context.mounted) return;
    final (f, action) = r;
    switch (action) {
      case 'save':
        final name = await askText(context,
            title: tr('Nome do filtro'), initial: f.isEmpty ? 'Tudo' : f.summary(), confirm: tr('Salvar'));
        if (name == null || name.isEmpty) return;
        await saveView(scope, name, f);
      case 'copy':
        await applyView(scope, f);
        if (context.mounted) await _copy(context, f);
      default:
        await applyView(scope, f);
    }
    onChanged();
  }

  Future<void> _copy(BuildContext context, PrepFilter f) async {
    final db = LibraryDb.instance;
    final folders = {for (final x in await db.allFolders()) x.id!: x};
    final games = (await treeGames(from, folders, light: true)).where((g) => f.matches(g, colorOfGame(g, folders))).toList();
    if (!context.mounted) return;
    if (games.isEmpty) {
      toast(context, tr('Nenhuma partida passa nesse filtro.'), important: true);
      return;
    }
    // fontes são só leitura: a subpasta vai para o oponente
    final parent = from.kind == 'source' ? scope : from;
    final name = await askText(context,
        title: tr('Copiar ${games.length} partida(s) para a subpasta'), initial: f.isEmpty ? 'Cópia' : f.summary(), confirm: tr('Copiar'));
    if (name == null || name.isEmpty) return;
    final folder = Folder(parentId: parent.id, name: name);
    await db.insertFolder(folder);
    await db.insertGames([
      for (final g in games)
        g.copy()
          ..id = null
          ..uid = ''
          ..folderId = folder.id
          ..createdAt = DateTime.now().millisecondsSinceEpoch
          ..openedAt = 0
    ]);
    PositionIndexer.instance.catchUp();
    if (context.mounted) toast(context, tr('${games.length} partida(s) copiadas para "$name".'), important: true);
  }

  @override
  Widget build(BuildContext context) {
    final active = activeFilter(scope);
    final current = activeViewName(scope);
    final temporary = !active.isEmpty && current == null;
    Widget chip(String label, bool selected, VoidCallback onTap, {VoidCallback? onLong}) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: GestureDetector(
            onLongPress: onLong,
            child: ChoiceChip(
              label: Text(tr(label), style: const TextStyle(fontSize: 12)),
              selected: selected,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => onTap(),
            ),
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(children: [
        chip('Tudo', active.isEmpty, () async {
          await applyView(scope, PrepFilter());
          onChanged();
        }),
        for (final v in savedViews(scope))
          chip(v.name, current == v.name, () async {
            await applyView(scope, v.filter);
            onChanged();
          }, onLong: () async {
            if (await confirm(context, 'Apagar o filtro "${v.name}"?', 'As partidas não são apagadas.')) {
              await deleteView(scope, v.name);
              onChanged();
            }
          }),
        if (temporary)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: InputChip(
              label: Text(tr(active.summary()), style: const TextStyle(fontSize: 12, color: AppColors.analysis)),
              side: const BorderSide(color: AppColors.analysis),
              visualDensity: VisualDensity.compact,
              tooltip: tr('Filtro do momento (não salvo)'),
              onPressed: () => _edit(context),
              onDeleted: () async {
                await applyView(scope, PrepFilter());
                onChanged();
              },
            ),
          ),
        ActionChip(
          avatar: const Icon(Icons.filter_list, size: 16),
          label: Text(tr('Filtrar'), style: TextStyle(fontSize: 12)),
          visualDensity: VisualDensity.compact,
          onPressed: () => _edit(context),
        ),
      ]),
    );
  }
}
