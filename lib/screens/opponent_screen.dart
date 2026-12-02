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
  PrepFilter _filter = PrepFilter();

  Future<void> _create() async {
    final name = _name.text.trim();
    final acc = OpponentAccounts(chesscom: _chesscom.text.trim(), lichess: _lichess.text.trim());
    if (name.isEmpty || (acc.chesscom.isEmpty && acc.lichess.isEmpty)) {
      toast(context, 'Preencha o nome e pelo menos um usuário.', important: true);
      return;
    }
    final f = await createOpponent(widget.parentId, name, acc, _filter);
    PrepDownloads.instance.start(f);
    if (mounted) Navigator.of(context).pop<Object>(f.id);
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
                OutlinedButton.icon(
                  onPressed: () async {
                    final f = await editPrepFilter(context, _filter);
                    if (f != null) setState(() => _filter = f);
                  },
                  icon: const Icon(Icons.filter_list),
                  label: Text('Filtro: ${_filter.summary()}', maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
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
              'ele jogou. O filtro fica salvo na pasta e é usado no "Atualizar".',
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

/// Aviso quando o filtro mudou desde o último download (só para oponentes).
bool filterChangedSinceDownload(Folder f) {
  final m = folderMeta(f);
  final d = m['downloaded'];
  return d is String && d != folderFilter(f).downloadSignature;
}

/// Cor de destaque usada na pasta de oponentes.
const opponentColor = AppColors.loss;
