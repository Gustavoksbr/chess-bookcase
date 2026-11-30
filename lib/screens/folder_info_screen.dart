import 'package:flutter/material.dart';

import '../db/library_db.dart';
import '../db/models.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';

class FolderInfoScreen extends StatefulWidget {
  const FolderInfoScreen({super.key, required this.folder});
  final Folder folder;

  @override
  State<FolderInfoScreen> createState() => _FolderInfoScreenState();
}

class _FolderInfoScreenState extends State<FolderInfoScreen> {
  late final _name = TextEditingController(text: widget.folder.name);
  late final _event = TextEditingController(text: widget.folder.event);
  late final _site = TextEditingController(text: widget.folder.site);
  late final _tc = TextEditingController(text: widget.folder.timeControl);
  late final _notes = TextEditingController(text: widget.folder.notes);
  late String _start = widget.folder.dateStart;
  late String _end = widget.folder.dateEnd;
  bool _saved = false;

  Future<void> _save() async {
    if (_saved) return;
    _saved = true;
    final f = widget.folder;
    f.name = _name.text.trim().isEmpty ? f.name : _name.text.trim();
    f.event = _event.text.trim();
    f.site = _site.text.trim();
    f.timeControl = _tc.text.trim();
    f.notes = _notes.text.trim();
    f.dateStart = _start;
    f.dateEnd = _end;
    await LibraryDb.instance.updateFolder(f);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _save();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Informações da pasta'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: () async {
                  await _save();
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: const Text('Concluído'),
              ),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const SectionHeader('Pasta'),
            Panel(
              child: Column(
                children: [
                  LabeledField(label: 'Nome', controller: _name),
                  const SizedBox(height: 12),
                  LabeledField(label: 'Evento / torneio', controller: _event, hint: 'Ex.: Aberto de Florianópolis'),
                  const SizedBox(height: 12),
                  LabeledField(label: 'Local', controller: _site, hint: 'Ex.: Florianópolis, SC'),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: DateField(label: 'Início', value: _start, onChanged: (v) => setState(() => _start = v)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DateField(label: 'Fim', value: _end, onChanged: (v) => setState(() => _end = v)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LabeledField(label: 'Ritmo', controller: _tc, hint: 'Ex.: 90 min + 30 s'),
                  const SizedBox(height: 12),
                  LabeledField(label: 'Notas', controller: _notes, maxLines: 4),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Evento, local e ritmo são usados para preencher automaticamente as novas partidas desta pasta.',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
