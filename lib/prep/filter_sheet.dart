import 'package:flutter/material.dart';

import '../chess/pgn_io.dart';
import '../theme.dart';
import '../widgets/form_fields.dart';
import 'prep_filter.dart';
import '../i18n.dart';

/// Editor do filtro da preparação. Devolve o novo filtro ou null se cancelar.
Future<PrepFilter?> editPrepFilter(BuildContext context, PrepFilter initial,
    {String title = 'Filtro da preparação', bool showColor = false, String? copyLabel, PrepFilter? copyFrom, bool otb = false}) {
  return showModalBottomSheet<PrepFilter>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _FilterSheet(
      initial: initial.copy(),
      title: title,
      showColor: showColor,
      copyLabel: copyLabel,
      copyFrom: copyFrom,
      otb: otb,
    ),
  );
}

/// Filtro de ver (sobre as partidas que já estão no celular), com três saídas:
/// 'apply' (só agora), 'save' (vira filtro salvo) e 'copy' (copia para uma subpasta).
Future<(PrepFilter, String)?> editViewFilter(BuildContext context, PrepFilter initial) async {
  final r = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _FilterSheet(initial: initial.copy(), title: tr('Filtrar partidas'), viewActions: true),
  );
  return r is (PrepFilter, String) ? r : null;
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet(
      {required this.initial,
      required this.title,
      this.showColor = false,
      this.copyLabel,
      this.copyFrom,
      this.viewActions = false,
      this.otb = false});
  final bool viewActions;
  final bool otb;
  final PrepFilter initial;
  final String title;
  final bool showColor;
  final String? copyLabel;
  final PrepFilter? copyFrom;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late PrepFilter f = widget.initial;
  int _gen = 0; // muda quando o filtro inteiro é trocado (copiar), para refazer os campos

  void _done(String action) => Navigator.pop(context, (f, action));

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                    child: Text(tr(widget.title), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                if (widget.copyFrom != null)
                  TextButton.icon(
                    onPressed: () => setState(() {
                      f = widget.copyFrom!.copy();
                      _gen++;
                    }),
                    icon: const Icon(Icons.content_copy, size: 16),
                    label: Text(tr(widget.copyLabel ?? 'Copiar')),
                  ),
              ]),
              const SizedBox(height: 14),
              PrepFilterFields(key: ValueKey(_gen), filter: f, showColor: widget.showColor, otb: widget.otb),
              const SizedBox(height: 20),
              if (widget.viewActions) ...[
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () => _done('apply'),
                  child: Text(tr('Aplicar agora (não salva)')),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () => _done('save'),
                  icon: const Icon(Icons.bookmark_border),
                  label: Text(tr('Salvar como filtro… (vira um atalho)')),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () => _done('copy'),
                  icon: const Icon(Icons.create_new_folder_outlined),
                  label: Text(tr('Copiar essas partidas para uma subpasta')),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, (PrepFilter(color: f.color), 'apply')),
                  child: Text(tr('Limpar filtro (ver tudo)')),
                ),
              ] else
              Row(children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, PrepFilter(color: widget.showColor ? '' : f.color)),
                  child: Text(tr('Limpar filtro')),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(context, f),
                  child: Text(tr('Aplicar')),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}


/// Campos do filtro, para usar dentro de uma tela (ou da folha acima). Edita [filter]
/// no lugar e avisa em [onChanged].
///
/// [otb]: partidas presenciais (FIDE): sem bullet nem correspondência, e sem
/// "valendo rating" (no tabuleiro tudo vale rating FIDE ou não, e o PGN raramente diz).
/// [collapsible]: mostra só cor, ritmo e período; o resto fica em "Mais filtros".
class PrepFilterFields extends StatefulWidget {
  const PrepFilterFields({
    super.key,
    required this.filter,
    this.onChanged,
    this.showColor = false,
    this.otb = false,
    this.collapsible = false,
  });
  final PrepFilter filter;
  final ValueChanged<PrepFilter>? onChanged;
  final bool showColor;
  final bool otb;
  final bool collapsible;

  @override
  State<PrepFilterFields> createState() => _PrepFilterFieldsState();
}

const otbSpeedOptions = <String>['Clássico', 'Rápido', 'Blitz'];

class _PrepFilterFieldsState extends State<PrepFilterFields> {
  PrepFilter get f => widget.filter;
  late final _min = TextEditingController(text: f.minOppElo?.toString() ?? '');
  late final _max = TextEditingController(text: f.maxOppElo?.toString() ?? '');
  bool _more = false;

  @override
  void didUpdateWidget(PrepFilterFields old) {
    super.didUpdateWidget(old);
    if (!identical(old.filter, widget.filter)) {
      _min.text = f.minOppElo?.toString() ?? '';
      _max.text = f.maxOppElo?.toString() ?? '';
    }
  }

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  void _set(VoidCallback change) {
    setState(change);
    widget.onChanged?.call(f);
  }

  void _since(int months) {
    final d = DateTime.now();
    _set(() {
      f.from = pgnDateFrom(DateTime(d.year, d.month - months, d.day));
      f.to = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontSize: 12, color: AppColors.textMuted);
    final all = !widget.collapsible || _more;
    final speeds = widget.otb ? otbSpeedOptions : speedOptions;
    final period = f.from.isEmpty && f.to.isEmpty
        ? 'Todo o período'
        : f.to.isEmpty
            ? 'Desde ${displayDate(f.from)}'
            : f.from.isEmpty
                ? 'Até ${displayDate(f.to)}'
                : '${displayDate(f.from)} a ${displayDate(f.to)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showColor) ...[
          Text(tr('Partidas em que ele jogou de'), style: label),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 'white', label: Text(tr('Brancas'))),
                ButtonSegment(value: 'black', label: Text(tr('Pretas'))),
                ButtonSegment(value: '', label: Text(tr('As duas'))),
              ],
              selected: {f.color},
              onSelectionChanged: (v) => _set(() => f.color = v.first),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Text(tr('Ritmo (nenhum marcado = todos)'), style: label),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in speeds)
            FilterChip(
              label: Text(tr(s)),
              selected: f.speeds.contains(s),
              onSelected: (v) => _set(() => v ? f.speeds.add(s) : f.speeds.remove(s)),
            ),
        ]),
        const SizedBox(height: 16),
        Text(tr('Período'), style: label),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          if (!widget.otb) ActionChip(label: Text(tr('Últimos 3 meses')), onPressed: () => _since(3)),
          ActionChip(label: Text(tr('Último ano')), onPressed: () => _since(12)),
          ActionChip(label: Text(tr('2 anos')), onPressed: () => _since(24)),
          if (widget.otb) ActionChip(label: Text(tr('5 anos')), onPressed: () => _since(60)),
          ActionChip(
              label: Text(tr('Tudo')),
              onPressed: () => _set(() {
                    f.from = '';
                    f.to = '';
                  })),
        ]),
        if (!all)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(tr(period), style: const TextStyle(fontSize: 12.5, color: AppColors.textStrong)),
          ),
        if (all) ...[
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: DateField(label: tr('De'), value: f.from, onChanged: (v) => _set(() => f.from = v))),
            const SizedBox(width: 10),
            Expanded(child: DateField(label: tr('Até'), value: f.to, onChanged: (v) => _set(() => f.to = v))),
          ]),
          if (!widget.otb) ...[
            const SizedBox(height: 16),
            Text(tr('Valendo rating'), style: label),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: '', label: Text(tr('Tanto faz'))),
                  ButtonSegment(value: 'yes', label: Text(tr('Com rating'))),
                  ButtonSegment(value: 'no', label: Text(tr('Sem rating'))),
                ],
                selected: {f.rated},
                onSelectionChanged: (v) => _set(() => f.rated = v.first),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(tr('Rating do adversário dele'), style: label),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _min,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(hintText: tr('mínimo')),
                onChanged: (v) => _set(() => f.minOppElo = int.tryParse(v.trim())),
              ),
            ),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('a')),
            Expanded(
              child: TextField(
                controller: _max,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(hintText: tr('máximo')),
                onChanged: (v) => _set(() => f.maxOppElo = int.tryParse(v.trim())),
              ),
            ),
          ]),
        ],
        if (widget.collapsible)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _more = !_more),
              icon: Icon(_more ? Icons.expand_less : Icons.expand_more, size: 18),
              label: Text(tr(_more ? 'Menos filtros' : 'Mais filtros (datas, rating)')),
            ),
          ),
      ],
    );
  }
}
