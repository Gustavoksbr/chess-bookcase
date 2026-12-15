import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess/game_link.dart';
import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_fields.dart';
import '../main.dart';
import '../i18n.dart';

/// Informações opcionais da partida (jogadores, resultado, ritmo, evento…).
class GameInfoScreen extends StatefulWidget {
  const GameInfoScreen({super.key, required this.game, this.openGameAfter = false, this.readOnly = false});
  final GameRecord game;
  final bool openGameAfter;

  /// Partida baixada do site: só mostra os dados, como vieram.
  final bool readOnly;

  @override
  State<GameInfoScreen> createState() => _GameInfoScreenState();
}

class _GameInfoScreenState extends State<GameInfoScreen> {
  GameRecord get g => widget.game;
  late final _white = TextEditingController(text: g.white);
  late final _black = TextEditingController(text: g.black);
  late final _whiteElo = TextEditingController(text: g.whiteElo);
  late final _blackElo = TextEditingController(text: g.blackElo);
  late final _base = TextEditingController(text: g.timeInitial);
  late final _inc = TextEditingController(text: g.timeIncrement);
  late final _event = TextEditingController(text: g.event);
  late final _site = TextEditingController(text: g.site);
  late final _round = TextEditingController(text: g.round);
  late final _notes = TextEditingController(text: g.notes);
  late String _side = g.mySide;
  late String _result = g.result;
  late String _termination = g.termination;
  late String _speed = g.speed;
  late String _date = g.date;
  late List<String> _tags = g.tagList;
  String _folderEvent = '';
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    LibraryDb.instance.folderPath(g.folderId).then((path) {
      for (final f in path.reversed) {
        if (f.event.isNotEmpty) {
          if (mounted) setState(() => _folderEvent = f.event);
          return;
        }
      }
    });
  }

  Future<void> _save() async {
    if (_saved || widget.readOnly) return;
    _saved = true;
    g
      ..white = _white.text.trim()
      ..black = _black.text.trim()
      ..whiteElo = _whiteElo.text.trim()
      ..blackElo = _blackElo.text.trim()
      ..mySide = _side
      ..result = _result.isEmpty ? '*' : _result
      ..termination = _termination
      ..speed = _speed
      ..timeInitial = _base.text.trim()
      ..timeIncrement = _inc.text.trim()
      ..event = _event.text.trim()
      ..site = _site.text.trim()
      ..date = _date
      ..round = _round.text.trim()
      ..tags = _tags.join(', ')
      ..notes = _notes.text.trim();
    await LibraryDb.instance.updateGame(g);
  }

  Future<void> _done() async {
    await _save();
    if (!mounted) return;
    if (widget.openGameAfter) {
      HomeShell.openGame(context, g.id!);
      Navigator.of(context).pop(true);
    } else {
      Navigator.of(context).pop(true);
    }
  }

  void _updateSpeedFromTime() {
    final base = int.tryParse(_base.text.trim());
    if (base == null) return;
    final inc = int.tryParse(_inc.text.trim()) ?? 0;
    setState(() => _speed = speedFor(base * 60, inc));
  }

  Widget _readOnlyView() {
    final headers = headersFor(g)..removeWhere((k, v) => k.startsWith('Bookcase') || v.isEmpty || v == '?');
    return Scaffold(
      appBar: AppBar(title: Text(tr('Informações da partida'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(children: [
              Icon(Icons.lock_outline, size: 16, color: AppColors.textMuted),
              SizedBox(width: 6),
              Expanded(
                child: Text(tr('Partida baixada do site: os dados ficam como vieram. '
                    'Copie para outra pasta se quiser editar.'),
                    style: TextStyle(fontSize: 12)),
              ),
            ]),
          ),
          if (gameLink(g) case final link?)
            ListTile(
              leading: const Icon(Icons.open_in_new, color: AppColors.accent),
              title: Text(tr(gameLinkLabel(link)), style: const TextStyle(color: AppColors.accent)),
              subtitle: Text('$link', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
              onTap: () => openGameLink(context, link),
              onLongPress: () {
                Clipboard.setData(ClipboardData(text: '$link'));
                toast(context, tr('Link copiado.'), important: true);
              },
            ),
          for (final e in headers.entries)
            ListTile(
              dense: true,
              title: Text(tr(e.key), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
              subtitle: SelectableText(e.value, style: const TextStyle(fontSize: 14.5, color: AppColors.textStrong)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.readOnly) return _readOnlyView();
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _save();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Informações da partida')),
          actions: [
            if (gameLink(g) case final link?)
              IconButton(
                tooltip: gameLinkLabel(link),
                icon: const Icon(Icons.open_in_new),
                onPressed: () => openGameLink(context, link),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(onPressed: _done, child: Text(tr('Concluído'))),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(tr('Tudo é opcional. Os campos vazios ficam de fora do PGN.'), style: TextStyle(fontSize: 12)),
            ),
            SectionHeader(tr('Jogadores')),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _playerRow(true, _white, _whiteElo),
                  const SizedBox(height: 12),
                  _playerRow(false, _black, _blackElo),
                  const SizedBox(height: 14),
                  Text(tr('Eu joguei de'), style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(value: 'white', label: Text(tr('Brancas'))),
                        ButtonSegment(value: 'black', label: Text(tr('Pretas'))),
                        ButtonSegment(value: '', label: Text(tr('Não joguei'))),
                      ],
                      selected: {_side},
                      onSelectionChanged: (s) => setState(() => _side = s.first),
                    ),
                  ),
                ],
              ),
            ),
            SectionHeader(tr('Resultado')),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ChoiceChips(
                    options: const ['1-0', '1/2-1/2', '0-1', '*'],
                    labels: const {'1/2-1/2': '½-½', '*': '* (em andamento)'},
                    selected: _result,
                    onSelected: (v) => setState(() => _result = v.isEmpty ? '*' : v),
                  ),
                  const SizedBox(height: 14),
                  Text(tr('Motivo'), style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                  const SizedBox(height: 6),
                  ChoiceChips(
                    options: terminationOptions,
                    selected: _termination,
                    onSelected: (v) => setState(() => _termination = v),
                  ),
                ],
              ),
            ),
            SectionHeader(tr('Ritmo de jogo')),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ChoiceChips(options: speedOptions, selected: _speed, onSelected: (v) => setState(() => _speed = v)),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: LabeledField(
                          label: tr('Tempo inicial (min)'),
                          controller: _base,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => _updateSpeedFromTime(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: LabeledField(
                          label: tr('Incremento (s)'),
                          controller: _inc,
                          keyboardType: TextInputType.number,
                          onChanged: (_) => _updateSpeedFromTime(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            SectionHeader(tr('Evento')),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LabeledField(
                    label: tr(_folderEvent.isNotEmpty && _folderEvent == _event.text ? 'Torneio · herdado da pasta' : 'Torneio'),
                    controller: _event,
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                  LabeledField(label: tr('Local'), controller: _site),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: DateField(label: tr('Data'), value: _date, onChanged: (v) => setState(() => _date = v))),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 100,
                        child: LabeledField(label: tr('Rodada'), controller: _round, keyboardType: TextInputType.text),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            SectionHeader(tr('Abertura e etiquetas')),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (g.eco.isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(right: 10),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration:
                              BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(4)),
                          child: Text(g.eco,
                              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textStrong)),
                        ),
                      Expanded(
                        child: Text(
                          tr(g.opening.isEmpty ? 'Abertura detectada pelos lances' : g.opening),
                          style: TextStyle(color: g.opening.isEmpty ? AppColors.textFaint : AppColors.textStrong),
                        ),
                      ),
                      Text(tr('automático'), style: TextStyle(fontSize: 11, color: AppColors.textMuted)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final t in _tags)
                        InputChip(
                          label: Text(tr(t)),
                          onDeleted: () => setState(() => _tags.remove(t)),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 16, color: AppColors.accent),
                        label: Text(tr('etiqueta'), style: TextStyle(color: AppColors.accent)),
                        onPressed: () async {
                          final t = await askText(context, title: tr('Nova etiqueta'), hint: tr('Ex.: preparação'));
                          if (mounted && t != null && t.isNotEmpty && !_tags.contains(t)) {
                            setState(() => _tags = [..._tags, t.replaceAll(',', ' ')]);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LabeledField(label: tr('Notas'), controller: _notes, maxLines: 5),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _playerRow(bool white, TextEditingController name, TextEditingController elo) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14, right: 10),
          child: ColorSwatchBox(white: white, size: 16),
        ),
        Expanded(child: LabeledField(label: tr(white ? 'Brancas' : 'Pretas'), controller: name)),
        const SizedBox(width: 10),
        SizedBox(
          width: 84,
          child: LabeledField(label: tr('Rating'), controller: elo, keyboardType: TextInputType.number),
        ),
      ],
    );
  }
}
