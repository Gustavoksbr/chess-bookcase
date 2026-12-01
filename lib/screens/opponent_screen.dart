import 'package:flutter/material.dart';

import '../db/library_db.dart';
import '../db/models.dart';
import '../main.dart';
import '../prep/opening_tree.dart';
import '../prep/opponents.dart';
import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';

/// Cria a pasta de preparação contra um oponente e baixa as partidas dele.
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
  int _max = 200;
  bool _busy = false;
  String? _status;

  Future<void> _create() async {
    final name = _name.text.trim();
    final acc = OpponentAccounts(chesscom: _chesscom.text.trim(), lichess: _lichess.text.trim());
    if (name.isEmpty || (acc.chesscom.isEmpty && acc.lichess.isEmpty)) {
      toast(context, 'Preencha o nome e pelo menos um usuário.', important: true);
      return;
    }
    setState(() => _busy = true);
    final f = await createOpponent(widget.parentId, name, acc);
    final r = await updateOpponent(f, maxGames: _max, onProgress: (s) {
      if (mounted) setState(() => _status = s);
    });
    if (!mounted) return;
    if (r.errors.isNotEmpty) toast(context, r.errors.join('\n'), important: true);
    Navigator.of(context).pop<Object>(f.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Preparar contra oponente')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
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
                  const SizedBox(height: 8),
                  Row(children: [
                    const Text('Últimas partidas de cada site', style: TextStyle(fontSize: 13)),
                    Expanded(
                      child: Slider(
                        value: _max.toDouble(),
                        min: 50,
                        max: 1000,
                        divisions: 19,
                        onChanged: (v) => setState(() => _max = v.round()),
                      ),
                    ),
                    Text('$_max', style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.accent)),
                  ]),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _busy ? null : _create,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                    icon: _busy
                        ? const SizedBox(
                            width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.track_changes),
                    label: Text(_busy ? (_status ?? 'Criando…') : 'Criar e baixar partidas'),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Text(
                'Cria a pasta do oponente com as subpastas Chess.com e Lichess, cada uma com Brancas e Pretas '
                '(a cor que ele jogou). Depois use "Atualizar" na pasta para trazer só as partidas novas, '
                'e a aba Árvore do explorador para ver o que ele joga em cada posição.',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Atualiza as partidas do oponente mostrando o progresso.
Future<void> runOpponentUpdate(BuildContext context, Folder f) async {
  final status = ValueNotifier<String>('Começando…');
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      content: Row(children: [
        const CircularProgressIndicator(),
        const SizedBox(width: 16),
        Expanded(child: ValueListenableBuilder(valueListenable: status, builder: (_, s, __) => Text(s))),
      ]),
    ),
  );
  final r = await updateOpponent(f, onProgress: (s) => status.value = s);
  if (!context.mounted) return;
  Navigator.of(context).pop();
  toast(
    context,
    [
      '${r.added} partida(s) nova(s)${r.skipped > 0 ? ', ${r.skipped} já estavam salvas' : ''}.',
      ...r.errors,
    ].join('\n'),
    important: true,
  );
}

/// Monta a árvore da pasta e abre como rascunho no tabuleiro (dá para copiar o PGN).
Future<void> openTreeOnBoard(BuildContext context, Folder f, String color) async {
  final db = LibraryDb.instance;
  final folders = {for (final x in await db.allFolders()) x.id!: x};
  final games = (await db.gamesDeep(f.id!)).where((g) => color.isEmpty || colorOfGame(g, folders) == color).toList();
  if (!context.mounted) return;
  if (games.isEmpty) {
    toast(context, 'Nenhuma partida nessa pasta${color.isEmpty ? '' : ' com essa cor'}.', important: true);
    return;
  }
  final tree = await OpeningTree.build(games);
  final moves = tree.toMoveTree();
  AppSettings.instance.treeFolderId = f.id;
  AppSettings.instance.treeColor = color;
  if (!context.mounted) return;
  HomeShell.openDraft(context, moves.toMovetext());
}
