import 'package:flutter/material.dart';

import '../chess/pgn_io.dart';
import '../theme.dart';
import '../widgets/form_fields.dart';
import 'prep_filter.dart';

/// Editor do filtro da preparação. Devolve o novo filtro ou null se cancelar.
Future<PrepFilter?> editPrepFilter(BuildContext context, PrepFilter initial,
    {String title = 'Filtro da preparação', bool showColor = false, String? copyLabel, PrepFilter? copyFrom}) {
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
    builder: (ctx) => _FilterSheet(initial: initial.copy(), title: 'Filtrar partidas', viewActions: true),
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
      this.viewActions = false});
  final bool viewActions;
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
  late final _min = TextEditingController(text: f.minOppElo?.toString() ?? '');
  late final _max = TextEditingController(text: f.maxOppElo?.toString() ?? '');

  void _done(String action) {
    f.minOppElo = int.tryParse(_min.text.trim());
    f.maxOppElo = int.tryParse(_max.text.trim());
    Navigator.pop(context, (f, action));
  }

  void _since(int months) {
    final d = DateTime.now();
    setState(() {
      f.from = pgnDateFrom(DateTime(d.year, d.month - months, d.day));
      f.to = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = const TextStyle(fontSize: 12, color: AppColors.textMuted);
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
                    child: Text(widget.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                if (widget.copyFrom != null)
                  TextButton.icon(
                    onPressed: () => setState(() {
                      f = widget.copyFrom!.copy();
                      _min.text = f.minOppElo?.toString() ?? '';
                      _max.text = f.maxOppElo?.toString() ?? '';
                    }),
                    icon: const Icon(Icons.content_copy, size: 16),
                    label: Text(widget.copyLabel ?? 'Copiar'),
                  ),
              ]),
              const SizedBox(height: 14),
              if (widget.showColor) ...[
                Text('Partidas em que ele jogou de', style: label),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'white', label: Text('Brancas')),
                      ButtonSegment(value: 'black', label: Text('Pretas')),
                      ButtonSegment(value: '', label: Text('As duas')),
                    ],
                    selected: {f.color},
                    onSelectionChanged: (v) => setState(() => f.color = v.first),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Text('Ritmo (nenhum marcado = todos)', style: label),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final s in speedOptions)
                  FilterChip(
                    label: Text(s),
                    selected: f.speeds.contains(s),
                    onSelected: (v) => setState(() => v ? f.speeds.add(s) : f.speeds.remove(s)),
                  ),
              ]),
              const SizedBox(height: 16),
              Text('Período', style: label),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                ActionChip(label: const Text('Últimos 3 meses'), onPressed: () => _since(3)),
                ActionChip(label: const Text('Último ano'), onPressed: () => _since(12)),
                ActionChip(label: const Text('2 anos'), onPressed: () => _since(24)),
                ActionChip(
                    label: const Text('Tudo'),
                    onPressed: () => setState(() {
                          f.from = '';
                          f.to = '';
                        })),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: DateField(label: 'De', value: f.from, onChanged: (v) => setState(() => f.from = v))),
                const SizedBox(width: 10),
                Expanded(child: DateField(label: 'Até', value: f.to, onChanged: (v) => setState(() => f.to = v))),
              ]),
              const SizedBox(height: 16),
              Text('Valendo rating', style: label),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: '', label: Text('Tanto faz')),
                    ButtonSegment(value: 'yes', label: Text('Com rating')),
                    ButtonSegment(value: 'no', label: Text('Sem rating')),
                  ],
                  selected: {f.rated},
                  onSelectionChanged: (v) => setState(() => f.rated = v.first),
                ),
              ),
              const SizedBox(height: 16),
              Text('Rating do adversário dele', style: label),
              const SizedBox(height: 6),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _min,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(hintText: 'mínimo'),
                  ),
                ),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('a')),
                Expanded(
                  child: TextField(
                    controller: _max,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(hintText: 'máximo'),
                  ),
                ),
              ]),
              const SizedBox(height: 20),
              if (widget.viewActions) ...[
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () => _done('apply'),
                  child: const Text('Aplicar agora (não salva)'),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () => _done('save'),
                  icon: const Icon(Icons.bookmark_border),
                  label: const Text('Salvar como filtro… (vira um atalho)'),
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () => _done('copy'),
                  icon: const Icon(Icons.create_new_folder_outlined),
                  label: const Text('Copiar essas partidas para uma subpasta'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, (PrepFilter(color: f.color), 'apply')),
                  child: const Text('Limpar filtro (ver tudo)'),
                ),
              ] else
              Row(children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, PrepFilter(color: widget.showColor ? '' : f.color)),
                  child: const Text('Limpar filtro'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () {
                    f.minOppElo = int.tryParse(_min.text.trim());
                    f.maxOppElo = int.tryParse(_max.text.trim());
                    Navigator.pop(context, f);
                  },
                  child: const Text('Aplicar'),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
