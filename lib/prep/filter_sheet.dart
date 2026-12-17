import 'package:flutter/material.dart';

import '../chess/pgn_io.dart';
import '../theme.dart';
import '../widgets/form_fields.dart';
import '../widgets/site_icon.dart';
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
///
/// [sites]: as fontes de onde vêm as partidas (mostra a escolha de fonte se houver
/// mais de uma); [tournaments]: os torneios das partidas FIDE, um cartão cada;
/// [unknownSpeed]: há partidas sem ritmo (aparece "Ritmo desconhecido").
Future<(PrepFilter, String)?> editViewFilter(BuildContext context, PrepFilter initial,
    {List<String> sites = const [], List<TourOption> tournaments = const [], bool unknownSpeed = false}) async {
  final r = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _FilterSheet(
      initial: initial.copy(),
      title: tr('Filtrar partidas'),
      viewActions: true,
      sites: sites,
      tournaments: tournaments,
      unknownSpeed: unknownSpeed,
    ),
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
      this.otb = false,
      this.sites = const [],
      this.tournaments = const [],
      this.unknownSpeed = false});
  final bool viewActions;
  final bool otb;
  final List<String> sites;
  final List<TourOption> tournaments;
  final bool unknownSpeed;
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

  /// A FIDE entra nas partidas filtradas (para mostrar os torneios)?
  bool get _otbShown => widget.sites.contains('otb') && (f.sites.isEmpty || f.sites.contains('otb'));

  /// Só partidas FIDE: as opções ficam as do presencial (sem bullet nem "valendo rating").
  bool get _onlyOtb =>
      widget.sites.isNotEmpty &&
      (f.sites.isEmpty ? widget.sites.every((s) => s == 'otb') : f.sites.every((s) => s == 'otb'));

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
              if (widget.sites.length > 1) ...[
                Text(tr('Fonte (nenhuma marcada = todas)'), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final s in widget.sites)
                    FilterChip(
                      avatar: SiteIcon(s, size: 18),
                      label: Text(tr(sourceName(s))),
                      selected: f.sites.contains(s),
                      onSelected: (v) => setState(() {
                        v ? f.sites.add(s) : f.sites.remove(s);
                        if (!_otbShown) f.events.clear(); // torneio só faz sentido com a FIDE
                      }),
                    ),
                ]),
                const SizedBox(height: 16),
              ],
              if (_otbShown && widget.tournaments.isNotEmpty) ...[
                _TournamentPicker(
                    tournaments: widget.tournaments, selected: f.events, onChanged: () => setState(() {})),
                const SizedBox(height: 16),
              ],
              PrepFilterFields(
                key: ValueKey(_gen),
                filter: f,
                showColor: widget.showColor,
                otb: widget.otb || _onlyOtb,
                showUnknownSpeed: widget.unknownSpeed,
              ),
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
    this.showUnknownSpeed = false,
  });
  final bool showUnknownSpeed;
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

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontSize: 12, color: AppColors.textMuted);
    final all = !widget.collapsible || _more;
    final speeds = [...(widget.otb ? otbSpeedOptions : speedOptions), if (widget.showUnknownSpeed) unknownSpeed];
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
              label: Text(tr(s == unknownSpeed ? 'Ritmo desconhecido' : s)),
              selected: f.speeds.contains(s),
              onSelected: (v) => _set(() => v ? f.speeds.add(s) : f.speeds.remove(s)),
            ),
        ]),
        const SizedBox(height: 16),
        Text(tr('Período (vazio = sem limite)'), style: label),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: DateField(label: tr('De'), value: f.from, onChanged: (v) => _set(() => f.from = v))),
          const SizedBox(width: 10),
          Expanded(child: DateField(label: tr('Até'), value: f.to, onChanged: (v) => _set(() => f.to = v))),
        ]),
        if (all) ...[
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
              label: Text(tr(_more ? 'Menos filtros' : 'Mais filtros (rating)')),
            ),
          ),
      ],
    );
  }
}


/// Um torneio das partidas FIDE, para o filtro.
class TourOption {
  TourOption(this.event, this.date, this.games, this.origin);
  final String event; // o Event das partidas (é o que o filtro guarda)
  final String date; // data PGN da partida mais recente
  final int games;
  final String origin; // 'chessresults' ou 'lichess'
}

/// Cartões dos torneios (marcados = só esses; nenhum = todos), com busca se forem muitos.
class _TournamentPicker extends StatefulWidget {
  const _TournamentPicker({required this.tournaments, required this.selected, required this.onChanged});
  final List<TourOption> tournaments;
  final Set<String> selected;
  final VoidCallback onChanged;

  @override
  State<_TournamentPicker> createState() => _TournamentPickerState();
}

class _TournamentPickerState extends State<_TournamentPicker> {
  String _q = '';
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final list = widget.tournaments.where((t) => q.isEmpty || t.event.toLowerCase().contains(q)).toList();
    const max = 8;
    final shown = _all || q.isNotEmpty ? list : list.take(max).toList();
    final sel = widget.selected;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const SiteIcon('otb', size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
              tr(sel.isEmpty ? 'Torneios (nenhum marcado = todos)' : 'Torneios: ${sel.length} marcado(s)'),
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ),
        if (sel.isNotEmpty)
          TextButton(
            onPressed: () {
              sel.clear();
              widget.onChanged();
            },
            child: Text(tr('Limpar')),
          ),
      ]),
      if (widget.tournaments.length > 6)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Procurar torneio'), isDense: true),
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
      for (final t in shown)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Material(
            color: sel.contains(t.event) ? AppColors.accent.withValues(alpha: 0.16) : AppColors.surface2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: sel.contains(t.event) ? AppColors.accent : AppColors.border),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                sel.contains(t.event) ? sel.remove(t.event) : sel.add(t.event);
                widget.onChanged();
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                child: Row(children: [
                  SiteIcon(t.origin, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.event.isEmpty ? tr('(torneio sem nome)') : t.event,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, color: AppColors.textStrong)),
                      const SizedBox(height: 2),
                      Text(tr('${displayDate(t.date)} · ${t.games} partida(s)'),
                          style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                    ]),
                  ),
                  Icon(sel.contains(t.event) ? Icons.check_circle : Icons.circle_outlined,
                      size: 20, color: sel.contains(t.event) ? AppColors.accent : AppColors.textFaint),
                ]),
              ),
            ),
          ),
        ),
      if (!_all && q.isEmpty && list.length > max)
        TextButton(
          onPressed: () => setState(() => _all = true),
          child: Text(tr('Ver todos os ${list.length} torneios')),
        ),
    ]);
  }
}
