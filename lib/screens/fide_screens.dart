import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db/library_db.dart';
import '../db/models.dart';
import '../prep/opponents.dart';
import '../prep/otb.dart';
import '../prep/prep_filter.dart' show folderMeta;
import '../theme.dart';
import '../widgets/common.dart';
import '../i18n.dart';

/// Busca um jogador na base FIDE (por nome ou ID) e devolve o escolhido.
/// Abre por baixo, com o mesmo campo usado em "Preparar contra oponente".
Future<FidePlayer?> pickFidePlayer(BuildContext context, {String initialQuery = ''}) =>
    showModalBottomSheet<FidePlayer>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('Jogador FIDE'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            FidePlayerField(initialQuery: initialQuery, autofocus: true, onPicked: (p) => Navigator.pop(ctx, p)),
          ]),
        ),
      ),
    );

/// Campo de busca de jogador FIDE com as sugestões logo abaixo (como o campo de
/// usuário do Lichess e do Chess.com). Com [selected], mostra o escolhido e "Trocar".
class FidePlayerField extends StatefulWidget {
  const FidePlayerField({
    super.key,
    required this.onPicked,
    this.selected,
    this.onClear,
    this.initialQuery = '',
    this.autofocus = false,
  });
  final ValueChanged<FidePlayer> onPicked;
  final FidePlayer? selected;
  final VoidCallback? onClear;
  final String initialQuery;
  final bool autofocus;

  @override
  State<FidePlayerField> createState() => _FidePlayerFieldState();
}

class _FidePlayerFieldState extends State<FidePlayerField> {
  late final _ctrl = TextEditingController(text: widget.initialQuery);
  Timer? _debounce;
  List<FidePlayer> _results = [];
  bool _loading = false;
  String _error = '';
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    if (widget.selected == null && widget.initialQuery.trim().length >= 3) _search();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _search);
    setState(() {});
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (q.length < 3) {
      setState(() => _results = []);
      return;
    }
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final r = await searchFide(q);
      if (!mounted || seq != _seq) return;
      setState(() => _results = r);
    } catch (e) {
      if (!mounted || seq != _seq) return;
      setState(() => _error = 'Não deu para buscar (sem conexão?).');
    } finally {
      if (mounted && seq == _seq) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    if (sel != null) {
      return Material(
        color: AppColors.accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        child: ListTile(
          title: Text(sel.name, style: const TextStyle(color: AppColors.textStrong, fontWeight: FontWeight.w600)),
          subtitle: Text(tr('${sel.subtitle}\n${sel.ratingsLine}')),
          isThreeLine: true,
          trailing: widget.onClear == null
              ? null
              : TextButton(
                  onPressed: () {
                    if (_ctrl.text.trim().isEmpty) _ctrl.text = sel.name;
                    widget.onClear!();
                    unawaited(_search());
                  },
                  child: Text(tr('Trocar'))),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: _ctrl,
        autofocus: widget.autofocus,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(
          labelText: tr('Nome ou ID FIDE'),
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _loading
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
              : null,
        ),
        onChanged: _onChanged,
        onSubmitted: (_) => _search(),
      ),
      const SizedBox(height: 4),
      Text(tr('Base de jogadores da FIDE (via Lichess). Dica: "Sobrenome Nome" acha mais fácil.'),
          style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
      if (_error.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr(_error), style: const TextStyle(color: AppColors.loss))),
      for (final p in _results.take(8))
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(p.name, style: const TextStyle(color: AppColors.textStrong)),
          subtitle: Text(tr('${p.subtitle}\n${p.ratingsLine}')),
          isThreeLine: true,
          onTap: () {
            FocusScope.of(context).unfocus();
            widget.onPicked(p);
          },
        ),
      if (!_loading && _results.isEmpty && _ctrl.text.trim().length >= 3 && _error.isEmpty && _seq > 0)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(tr('Ninguém encontrado. Jogadores sem rating FIDE não estão nessa base.'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5)),
        ),
    ]);
  }
}

Future<void> _open(BuildContext context, String url) async {
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) toast(context, tr('Não consegui abrir o navegador.'), important: true);
}

/// Ficha FIDE no topo da pasta do oponente, com atalhos para achar mais partidas.
class FideCard extends StatefulWidget {
  const FideCard({super.key, required this.folder, required this.onChanged});
  final Folder folder;
  final VoidCallback onChanged;

  @override
  State<FideCard> createState() => _FideCardState();
}

class _FideCardState extends State<FideCard> {
  List<(int, int, int)> _history = [];
  String _historyKind = '';
  int? _loadedFor;

  FidePlayer? get _p => folderFide(widget.folder);

  void _loadHistory() {
    final p = _p;
    if (p == null || _loadedFor == p.id) return;
    _loadedFor = p.id;
    fideHistory(p.id).then((h) {
      if (!mounted) return;
      // o ritmo com mais pontos
      final best = h.entries.where((e) => e.value.length >= 2).fold<MapEntry<String, List<(int, int, int)>>?>(
          null, (a, e) => a == null || e.value.length > a.value.length ? e : a);
      setState(() {
        _history = best?.value ?? [];
        _historyKind = switch (best?.key) { 'standard' => 'Clássico', 'rapid' => 'Rápido', 'blitz' => 'Blitz', _ => '' };
      });
    }).catchError((Object _) {});
  }

  Future<void> _link() async {
    final p = await pickFidePlayer(context, initialQuery: _p?.name ?? widget.folder.name);
    if (p == null) return;
    setFolderFide(widget.folder, p);
    await LibraryDb.instance.updateFolder(widget.folder);
    _loadedFor = null;
    widget.onChanged();
  }

  Future<void> _refresh() async {
    final p = _p;
    if (p == null) return;
    try {
      final fresh = await getFide(p.id);
      setFolderFide(widget.folder, fresh);
      await LibraryDb.instance.updateFolder(widget.folder);
      _loadedFor = null;
      widget.onChanged();
      if (mounted) toast(context, tr('Ficha atualizada.'), important: true);
    } catch (_) {
      if (mounted) toast(context, tr('Sem conexão para atualizar a ficha.'), important: true);
    }
  }

  void _shortcuts() {
    final p = _p;
    final name = p?.name ?? widget.folder.name;
    // "Sobrenome, Nome" → "Nome Sobrenome" para a busca
    final natural = name.contains(',') ? name.split(',').reversed.map((e) => e.trim()).join(' ') : name;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(tr('Procurar mais partidas e contas dele'), style: TextStyle(fontSize: 16)),
          ),
          if (p != null)
            ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: Text(tr('Perfil na FIDE')),
              subtitle: Text(tr('Torneios e histórico de rating')),
              onTap: () => _open(context, 'https://ratings.fide.com/profile/${p.id}'),
            ),
          ListTile(
            leading: const Icon(Icons.emoji_events_outlined),
            title: Text(tr('Chess-results')),
            subtitle: Text(tr('Busca de jogador: torneios, emparceiramentos e às vezes o PGN')),
            onTap: () => _open(context, 'https://chess-results.com/SpielerSuche.aspx?lan=10'),
          ),
          ListTile(
            leading: const Icon(Icons.travel_explore),
            title: Text(tr('Google: contas online')),
            subtitle: Text(tr('"$natural" no Chess.com e no Lichess')),
            onTap: () => _open(
                context,
                'https://www.google.com/search?q=${Uri.encodeQueryComponent('"$natural" (chess.com OR lichess.org)')}'),
          ),
          ListTile(
            leading: const Icon(Icons.search),
            title: Text(tr('Google: xadrez')),
            subtitle: Text(tr('"$natural" xadrez')),
            onTap: () =>
                _open(context, 'https://www.google.com/search?q=${Uri.encodeQueryComponent('"$natural" xadrez')}'),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p != null) _loadHistory();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (p == null)
          Row(children: [
            Expanded(
              child: Text(tr('Sem ficha FIDE. Vincule para ver o rating e buscar as partidas de torneio dele.'),
                  style: TextStyle(fontSize: 12.5)),
            ),
            TextButton.icon(onPressed: _link, icon: const Icon(Icons.badge_outlined, size: 18), label: Text(tr('Vincular'))),
          ])
        else ...[
          Row(children: [
            const Icon(Icons.badge_outlined, size: 16, color: AppColors.accent),
            const SizedBox(width: 6),
            Expanded(
              child: SelectableText(p.name,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_horiz, size: 20),
              onSelected: (v) {
                if (v == 'refresh') _refresh();
                if (v == 'change') _link();
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'refresh', child: Text(tr('Atualizar ficha'))),
                PopupMenuItem(value: 'change', child: Text(tr('Trocar jogador FIDE'))),
              ],
            ),
          ]),
          Row(children: [
            Expanded(child: SelectableText(p.subtitle, style: const TextStyle(fontSize: 12))),
            InkWell(
              onTap: () {
                Clipboard.setData(ClipboardData(text: '${p.id}'));
                toast(context, tr('ID FIDE ${p.id} copiado.'), important: true);
              },
              child: Padding(
                padding: EdgeInsets.all(6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.copy, size: 14, color: AppColors.accent),
                  SizedBox(width: 4),
                  Text(tr('Copiar ID'), style: TextStyle(fontSize: 12, color: AppColors.accent)),
                ]),
              ),
            ),
          ]),
          SelectableText(p.ratingsLine, style: const TextStyle(fontSize: 12.5, color: AppColors.textStrong)),
          if (_history.length >= 2) ...[
            const SizedBox(height: 6),
            SizedBox(height: 36, child: CustomPaint(size: Size.infinite, painter: _Spark(_history))),
            Text(
              tr('$_historyKind: ${_history.first.$3} (${_history.first.$2.toString().padLeft(2, '0')}/${_history.first.$1})'
              ' → ${_history.last.$3} (${_history.last.$2.toString().padLeft(2, '0')}/${_history.last.$1})'),
              style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
            ),
          ],
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _shortcuts,
            icon: const Icon(Icons.travel_explore, size: 18),
            label: Text(tr('Procurar partidas e contas dele')),
          ),
        ),
      ]),
    );
  }
}

class _Spark extends CustomPainter {
  _Spark(this.points);
  final List<(int, int, int)> points;

  @override
  void paint(Canvas canvas, Size size) {
    final xs = [for (final p in points) p.$1 * 12 + p.$2];
    final ys = [for (final p in points) p.$3];
    final x0 = xs.first, x1 = xs.last == xs.first ? xs.first + 1 : xs.last;
    var y0 = ys.reduce((a, b) => a < b ? a : b), y1 = ys.reduce((a, b) => a > b ? a : b);
    if (y1 == y0) y1 = y0 + 1;
    Offset at(int i) => Offset((xs[i] - x0) / (x1 - x0) * size.width,
        size.height - 2 - (ys[i] - y0) / (y1 - y0) * (size.height - 4));
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < points.length; i++) {
      // degraus: o rating vale até o próximo registro
      path.lineTo(at(i).dx, at(i - 1).dy);
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = AppColors.accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6);
  }

  @override
  bool shouldRepaint(_Spark old) => old.points != points;
}

/// Escolhe as transmissões do Lichess que a fonte presencial acompanha.
Future<bool> manageOtbTours(BuildContext context, Folder source) async {
  final changed = await Navigator.of(context)
      .push<bool>(MaterialPageRoute(builder: (_) => _ToursScreen(source)));
  return changed == true;
}

class _ToursScreen extends StatefulWidget {
  const _ToursScreen(this.source);
  final Folder source;

  @override
  State<_ToursScreen> createState() => _ToursScreenState();
}

class _ToursScreenState extends State<_ToursScreen> {
  late List<BroadcastTour> _tours = otbTours(widget.source);
  late final _ctrl = TextEditingController(text: _defaultQuery());
  List<BroadcastTour> _found = [];
  bool _loading = false;
  bool _changed = false;
  String _msg = '';

  String _defaultQuery() {
    final n = '${folderMeta(widget.source)['name'] ?? ''}';
    return n.contains(',') ? n.split(',').first.trim() : n;
  }

  Future<void> _save() async {
    await setOtbTours(widget.source, _tours);
    _changed = true;
    if (mounted) setState(() {});
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _loading = true;
      _msg = '';
    });
    try {
      final r = await searchBroadcasts(q);
      if (!mounted) return;
      setState(() {
        _found = r;
        if (r.isEmpty) _msg = 'Nenhuma transmissão encontrada. A busca só cobre transmissões oficiais do Lichess; '
            'para outras, cole o link.';
      });
    } catch (e) {
      if (mounted) setState(() => _msg = 'Não deu para buscar (sem conexão?).');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addLink() async {
    final link = await askText(context,
        title: tr('Link da transmissão no Lichess'), hint: tr('https://lichess.org/broadcast/…'), confirm: tr('Adicionar'));
    if (link == null || link.isEmpty || !mounted) return;
    try {
      final t = await resolveBroadcastLink(link);
      if (!mounted) return;
      if (t == null) {
        toast(context, tr('Esse link não parece ser de uma transmissão do Lichess.'), important: true);
        return;
      }
      _add(t);
    } catch (_) {
      if (mounted) toast(context, tr('Não consegui abrir esse link (sem conexão?).'), important: true);
    }
  }

  void _add(BroadcastTour t) {
    if (_tours.any((x) => x.id == t.id)) return;
    _tours = [..._tours, t];
    _save();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(tr('Torneios'))),
        body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
                tr('Ao atualizar, o app procura sozinho os torneios dele no Lichess (transmissões) e no '
                'chess-results, e guarda só as partidas dele. Aqui você pode acrescentar transmissões à mão.'),
                style: TextStyle(fontSize: 12.5)),
          ),
          if (otbFound(widget.source).isNotEmpty) ...[
            SectionHeader(tr('Encontrados automaticamente')),
            for (final t in [...otbFound(widget.source)]
              ..sort((a, b) => (a.isJunk || a.isOnline ? 1 : 0).compareTo(b.isJunk || b.isOnline ? 1 : 0) != 0
                  ? (a.isJunk || a.isOnline ? 1 : 0).compareTo(b.isJunk || b.isOnline ? 1 : 0)
                  : b.date.compareTo(a.date)))
              Opacity(
                opacity: t.isJunk || t.isOnline ? 0.55 : 1,
                child: ListTile(
                  dense: true,
                  leading: Icon(t.source == 'lichess' ? Icons.cell_tower : Icons.emoji_events_outlined, size: 20),
                  title: Text(t.name),
                  subtitle: Text(tr([
                    t.source == 'lichess' ? 'Lichess' : 'chess-results',
                    if (t.date.length >= 7) '${t.date.substring(5, 7)}/${t.date.substring(0, 4)}',
                    if (t.via == 'nome') 'achado pelo nome',
                    if (t.isJunk) 'ignorado: ${t.status.substring(5)}',
                    if (t.isOnline) 'ignorado: online',
                    if (t.status.startsWith('error:')) 'erro: ${t.status.substring(6)}',
                  ].join(' · '))),
                  trailing: Text(
                    tr(t.games > 0
                        ? '${t.games} partidas'
                        : t.isJunk || t.isOnline
                            ? ''
                            : t.status.isEmpty
                                ? 'a conferir'
                                : (t.source == 'lichess' || t.pgn ? '0 dele' : 'só resultados')),
                    style: TextStyle(fontSize: 12, color: t.games > 0 ? AppColors.good : AppColors.textMuted),
                  ),
                  onTap: t.url.isEmpty ? null : () => _open(context, t.url),
                ),
              ),
          ],
          SectionHeader(tr('Escolhidas à mão')),
          if (_tours.isEmpty)
            Padding(padding: EdgeInsets.all(16), child: Text(tr('Nenhuma ainda.'))),
          for (final t in _tours)
            ListTile(
              leading: const Icon(Icons.cell_tower),
              title: Text(t.name),
              trailing: IconButton(
                tooltip: tr('Parar de acompanhar'),
                icon: const Icon(Icons.close),
                onPressed: () {
                  _tours = _tours.where((x) => x.id != t.id).toList();
                  _save();
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton.icon(
              onPressed: _addLink,
              icon: const Icon(Icons.link),
              label: Text(tr('Colar link de uma transmissão')),
            ),
          ),
          SectionHeader(tr('Procurar nas transmissões oficiais')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _ctrl,
              decoration: InputDecoration(
                hintText: tr('Nome do jogador ou do torneio'),
                suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: _search),
              ),
              onSubmitted: (_) => _search(),
            ),
          ),
          if (_loading) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
          if (_msg.isNotEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(tr(_msg))),
          for (final t in _found)
            ListTile(
              title: Text(t.name),
              subtitle: t.date == null ? null : Text('${t.date!.day}/${t.date!.month}/${t.date!.year}'),
              trailing: _tours.any((x) => x.id == t.id)
                  ? const Icon(Icons.check, color: AppColors.good)
                  : IconButton(icon: const Icon(Icons.add), onPressed: () => _add(t)),
            ),
        ]),
      ),
    );
  }
}

/// Importa PGN (arquivo ou colado) para a fonte presencial.
Future<bool> importOtbFlow(BuildContext context, Folder source) async {
  final how = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(tr('Importar partidas de torneio'), style: TextStyle(fontSize: 16)),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(tr('Entram só as partidas em que ele aparece (pelo ID FIDE ou pelo nome).'),
              style: TextStyle(fontSize: 12)),
        ),
        ListTile(
            leading: const Icon(Icons.upload_file),
            title: Text(tr('Arquivo .pgn')),
            onTap: () => Navigator.pop(ctx, 'file')),
        ListTile(
            leading: const Icon(Icons.content_paste),
            title: Text(tr('Colar PGN')),
            onTap: () => Navigator.pop(ctx, 'paste')),
      ]),
    ),
  );
  if (how == null || !context.mounted) return false;
  String? text;
  if (how == 'file') {
    final file = await FilePicker.pickFile(type: FileType.any);
    if (file == null) return false;
    text = await const Utf8Decoder(allowMalformed: true).bind(file.readAsByteStream()).join();
  } else {
    text = await askText(context, title: tr('Cole o PGN'), maxLines: 10, confirm: tr('Importar'));
  }
  if (text == null || text.trim().isEmpty || !context.mounted) return false;
  final pgn = text;
  final r = await withLoading(context, tr('Importando…'), () => importOtbPgn(source, pgn));
  if (r == null || !context.mounted) return false;
  final (added, dup, notHim) = r;
  toast(
      context,
      tr('$added nova(s)'
      '${dup > 0 ? ', $dup já estavam aqui' : ''}'
      '${notHim > 0 ? ', $notHim sem ele (ignoradas)' : ''}.'),
      important: true);
  return added > 0;
}
