import 'package:flutter/material.dart';

import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../folder_defaults.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';
import '../i18n.dart';

class FolderInfoScreen extends StatefulWidget {
  const FolderInfoScreen({super.key, required this.folder});
  final Folder folder;

  @override
  State<FolderInfoScreen> createState() => _FolderInfoScreenState();
}

class _FolderInfoScreenState extends State<FolderInfoScreen> {
  late final _d = FolderDefaults.of(widget.folder);
  late final _name = TextEditingController(text: widget.folder.name);
  late final _event = TextEditingController(text: widget.folder.event);
  late final _site = TextEditingController(text: widget.folder.site);
  late final _base = TextEditingController(text: _d.base);
  late final _inc = TextEditingController(text: _d.inc);
  late final _notes = TextEditingController(text: widget.folder.notes);
  late String _start = widget.folder.dateStart;
  late String _end = widget.folder.dateEnd;
  bool _saved = false;

  void _collect() {
    final f = widget.folder;
    f.name = _name.text.trim().isEmpty ? f.name : _name.text.trim();
    f.event = _event.text.trim();
    f.site = _site.text.trim();
    f.notes = _notes.text.trim();
    f.dateStart = _start;
    f.dateEnd = _end;
    _d
      ..base = _base.text.trim()
      ..inc = _inc.text.trim();
    _d.saveTo(f);
  }

  Future<void> _save() async {
    if (_saved) return;
    _saved = true;
    _collect();
    await LibraryDb.instance.updateFolder(widget.folder);
  }

  void _updateSpeed() {
    final b = int.tryParse(_base.text.trim());
    if (b == null) return;
    setState(() => _d.speed = speedFor(b * 60, int.tryParse(_inc.text.trim()) ?? 0));
  }

  /// Preenche, nas partidas já existentes, os campos que estão vazios.
  Future<void> _applyToExisting() async {
    _collect();
    final db = LibraryDb.instance;
    await db.updateFolder(widget.folder);
    var changed = 0;
    for (final g in await db.gamesDeep(widget.folder.id!)) {
      final before = '${g.event}|${g.site}|${g.timeInitial}|${g.timeIncrement}|${g.speed}';
      await applyFolderDefaults(g, includeRound: false);
      if ('${g.event}|${g.site}|${g.timeInitial}|${g.timeIncrement}|${g.speed}' != before) {
        await db.updateGame(g, touch: false);
        changed++;
      }
    }
    if (mounted) toast(context, tr('$changed partida(s) completada(s) com os padrões.'), important: true);
  }

  Widget _check(String label, bool value, ValueChanged<bool> onChanged) => CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(tr(label), style: const TextStyle(fontSize: 13)),
        value: value,
        onChanged: (v) => setState(() => onChanged(v ?? false)),
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _save();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Configurar pasta')),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: () async {
                  await _save();
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: Text(tr('Concluído')),
              ),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SectionHeader(tr('Pasta')),
            Panel(
              child: Column(
                children: [
                  LabeledField(label: tr('Nome'), controller: _name),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                        child: DateField(label: tr('Início'), value: _start, onChanged: (v) => setState(() => _start = v))),
                    const SizedBox(width: 10),
                    Expanded(child: DateField(label: tr('Fim'), value: _end, onChanged: (v) => setState(() => _end = v))),
                  ]),
                  const SizedBox(height: 12),
                  LabeledField(label: tr('Notas'), controller: _notes, maxLines: 4),
                ],
              ),
            ),
            SectionHeader(tr('Padrões das partidas')),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                tr('Toda partida nova desta pasta (e das subpastas) já vem com os itens marcados. '
                'Cada partida pode ser alterada depois, fora do padrão.'),
                style: TextStyle(fontSize: 12),
              ),
            ),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _check('Evento / torneio', _d.event, (v) => _d.event = v),
                  LabeledField(label: tr('Evento'), controller: _event, hint: tr('Ex.: Aberto de Campo Mourão 2026')),
                  const SizedBox(height: 8),
                  _check('Local', _d.site, (v) => _d.site = v),
                  LabeledField(label: tr('Local'), controller: _site, hint: tr('Ex.: Campo Mourão, PR')),
                  const SizedBox(height: 8),
                  _check('Ritmo', _d.time, (v) => _d.time = v),
                  Row(children: [
                    Expanded(
                      child: LabeledField(
                        label: tr('Tempo (min)'),
                        controller: _base,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => _updateSpeed(),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: LabeledField(
                        label: tr('Incremento (s)'),
                        controller: _inc,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => _updateSpeed(),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  ChoiceChips(
                    options: speedOptions,
                    selected: _d.speed,
                    onSelected: (v) => setState(() => _d.speed = v),
                  ),
                  const SizedBox(height: 8),
                  _check('Numerar a rodada automaticamente (maior rodada da pasta + 1)', _d.autoRound,
                      (v) => _d.autoRound = v),
                  const SizedBox(height: 4),
                  OutlinedButton.icon(
                    onPressed: _applyToExisting,
                    icon: const Icon(Icons.done_all, size: 18),
                    label: Text(tr('Completar as partidas que já estão aqui')),
                  ),
                  Text(tr('Só preenche campos vazios; nada que você já escreveu é trocado.'),
                      style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
