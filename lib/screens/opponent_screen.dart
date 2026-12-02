import 'package:flutter/material.dart';

import '../db/library_db.dart';
import '../db/models.dart';
import '../main.dart';
import '../prep/filter_sheet.dart';
import '../prep/opening_tree.dart';
import '../prep/opponents.dart';
import '../prep/prep_filter.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';

/// Cria a pasta de preparação contra um oponente e começa a baixar as partidas
/// em segundo plano.
class OpponentScreen extends StatefulWidget {
  const OpponentScreen({super.key, required this.parentId});
  final int? parentId;

  @override
  State<OpponentScreen> createState() => _OpponentScreenState();
}

class _OpponentScreenState extends State<OpponentScreen> {
  final _name = TextEditingController();
  final _chesscom = TextEditingController();
  final _lichess = TextEditingController();
  PrepFilter _fc = PrepFilter();
  PrepFilter _fl = PrepFilter();

  Future<void> _create() async {
    final name = _name.text.trim();
    final acc = OpponentAccounts(chesscom: _chesscom.text.trim(), lichess: _lichess.text.trim());
    if (name.isEmpty || (acc.chesscom.isEmpty && acc.lichess.isEmpty)) {
      toast(context, 'Preencha o nome e pelo menos um usuário.', important: true);
      return;
    }
    final f = await createOpponent(widget.parentId, name, acc, chesscom: _fc, lichess: _fl);
    PrepDownloads.instance.start(f);
    if (mounted) Navigator.of(context).pop<Object>(f.id);
  }

  Widget _filterButton(String site, PrepFilter value, PrepFilter other, String copyLabel,
      ValueChanged<PrepFilter> onChanged) {
    return OutlinedButton.icon(
      onPressed: () async {
        final f = await editPrepFilter(context, value,
            title: 'Filtro do $site', showColor: true, copyLabel: copyLabel, copyFrom: other);
        if (f != null) onChanged(f);
      },
      icon: const Icon(Icons.filter_list),
      label: Text('$site: ${value.summary(withColor: true)}', maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Preparar contra oponente')),
      body: ListView(
        padding: const EdgeInsets.only(top: 12, bottom: 32),
        children: [
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LabeledField(label: 'Nome do oponente', controller: _name, hint: 'Ex.: João Silva'),
                const SizedBox(height: 12),
                LabeledField(label: 'Usuário no Chess.com (opcional)', controller: _chesscom),
                const SizedBox(height: 12),
                LabeledField(label: 'Usuário no Lichess (opcional)', controller: _lichess),
                const SizedBox(height: 12),
                _filterButton('Chess.com', _fc, _fl, 'Igual ao Lichess', (f) => setState(() => _fc = f)),
                const SizedBox(height: 8),
                _filterButton('Lichess', _fl, _fc, 'Igual ao Chess.com', (f) => setState(() => _fl = f)),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _create,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  icon: const Icon(Icons.track_changes),
                  label: const Text('Criar e baixar partidas'),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Text(
              'Baixa todas as partidas que passam no filtro (sem limite), em segundo plano: você pode usar o '
              'app enquanto isso. Elas ficam em Chess.com e Lichess, separadas em Brancas e Pretas pela cor que '
              'ele jogou. Os filtros (um para cada site) ficam salvos na pasta e são usados no "Atualizar".',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// Monta a árvore da pasta (com o filtro dela) e abre como rascunho no tabuleiro.
Future<void> openTreeOnBoard(BuildContext context, Folder f, String color) async {
  final db = LibraryDb.instance;
  final folders = {for (final x in await db.allFolders()) x.id!: x};
  final filter = folderFilter(f)..color = color;
  final games = (await db.gamesDeep(f.id!)).where((g) => filter.matches(g, colorOfGame(g, folders))).toList();
  if (!context.mounted) return;
  if (games.isEmpty) {
    toast(context, 'Nenhuma partida passa no filtro dessa pasta.', important: true);
    return;
  }
  final tree = await OpeningTree.build(games);
  final moves = tree.toMoveTree();
  AppSettings.instance.treeFolderId = f.id;
  if (!context.mounted) return;
  HomeShell.openDraft(context, moves.toMovetext());
}

/// Edita o filtro salvo na pasta.
Future<bool> editFolderFilter(BuildContext context, Folder f) async {
  final nf = await editPrepFilter(context, folderFilter(f));
  if (nf == null) return false;
  setFolderFilter(f, nf);
  await LibraryDb.instance.updateFolder(f);
  return true;
}

/// Aviso quando algum filtro mudou desde o último download (só para oponentes).
bool filterChangedSinceDownload(Folder f) => siteFiltersChanged(f);

/// Edita o filtro de download de um site ('chesscom' ou 'lichess') na pasta.
Future<bool> editSiteFilter(BuildContext context, Folder f, String site) async {
  final other = site == 'chesscom' ? 'lichess' : 'chesscom';
  final nf = await editPrepFilter(
    context,
    siteFilter(f, site),
    title: 'Filtro do ${site == 'chesscom' ? 'Chess.com' : 'Lichess'}',
    showColor: true,
    copyLabel: site == 'chesscom' ? 'Igual ao Lichess' : 'Igual ao Chess.com',
    copyFrom: siteFilter(f, other),
  );
  if (nf == null) return false;
  setSiteFilter(f, site, nf);
  await LibraryDb.instance.updateFolder(f);
  return true;
}

/// Cor de destaque usada na pasta de oponentes.
const opponentColor = AppColors.loss;
