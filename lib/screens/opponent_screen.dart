import 'package:flutter/material.dart';

import '../db/library_db.dart';
import '../db/models.dart';
import '../main.dart';
import '../prep/filter_sheet.dart';
import '../prep/opponents.dart';
import '../prep/prep_filter.dart';
import '../prep/views.dart';
import '../settings.dart';
import '../theme.dart';
import '../prep/otb.dart';
import '../widgets/common.dart';
import '../widgets/account_field.dart';
import 'fide_screens.dart';
import '../widgets/form_fields.dart';
import '../widgets/site_icon.dart';
import '../i18n.dart';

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
  PrepFilter _fo = PrepFilter();
  FidePlayer? _fide;
  final _verified = <String>{}; // contas escolhidas da lista (já conferidas)
  final _sites = <String>[]; // fontes abertas, na ordem em que foram escolhidas
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // os filtros só liberam depois de escolher a conta na lista
    _lichess.addListener(_refresh);
    _chesscom.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _name.dispose();
    _chesscom.dispose();
    _lichess.dispose();
    super.dispose();
  }

  bool _isVerified(String site) {
    final u = (site == 'lichess' ? _lichess : _chesscom).text.trim().toLowerCase();
    return u.isNotEmpty && _verified.contains('$site:$u');
  }

  Future<void> _toggleSite(String site) async {
    if (_sites.contains(site)) {
      setState(() => _sites.remove(site));
      return;
    }
    if (site == 'otb' && _fide == null) {
      await _pickFide();
      if (_fide == null) return;
    }
    setState(() => _sites.add(site));
  }

  Future<void> _pickFide() async {
    final p = await pickFidePlayer(context, initialQuery: _name.text.trim());
    if (p == null || !mounted) return;
    setState(() {
      _fide = p;
      if (_name.text.trim().isEmpty) {
        // "Silva, João" → "João Silva"
        _name.text = p.name.contains(',') ? p.name.split(',').reversed.map((e) => e.trim()).join(' ') : p.name;
      }
    });
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    final cc = _sites.contains('chesscom') ? _chesscom.text.trim() : '';
    final li = _sites.contains('lichess') ? _lichess.text.trim() : '';
    final fide = _sites.contains('otb') ? _fide : null;
    if (name.isEmpty || (cc.isEmpty && li.isEmpty && fide == null)) {
      toast(context, tr('Preencha o nome e escolha pelo menos uma conta ou o jogador FIDE.'), important: true);
      return;
    }
    setState(() => _busy = true);
    try {
      // confere as contas antes de criar qualquer coisa
      bool ok(String site, String u) => _verified.contains('$site:${u.toLowerCase()}');
      if (cc.isNotEmpty && !ok('chesscom', cc) && !await confirmAccount(context, 'chesscom', cc)) return;
      if (!mounted) return;
      if (li.isNotEmpty && !ok('lichess', li) && !await confirmAccount(context, 'lichess', li)) return;
      final f = await createOpponent(widget.parentId, name);
      if (li.isNotEmpty) await addSource(f, 'lichess', li, _fl);
      if (cc.isNotEmpty) await addSource(f, 'chesscom', cc, _fc);
      Folder? otb;
      if (fide != null) {
        setFolderFide(f, fide);
        await LibraryDb.instance.updateFolder(f);
        otb = await addOtbSource(f, fide, _fo);
      }
      if (cc.isNotEmpty || li.isNotEmpty) PrepDownloads.instance.start(f);
      // presencial: as transmissões e os PGNs ficam para depois, no cartão da fonte
      if (otb != null && mounted) {
        toast(context, tr('Fonte FIDE criada: o app procura os torneios dele sozinho; dá para acrescentar transmissões ou um PGN na fonte.'), important: true);
      }
      if (mounted) Navigator.of(context).pop<Object>(f.id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Botão grande de um site (Lichess, Chess.com, FIDE): toca para abrir ou fechar o cartão dele.
  Widget _siteButton(String site, String label) {
    final on = _sites.contains(site);
    return Expanded(
      child: Material(
        color: on ? AppColors.accent.withValues(alpha: 0.14) : AppColors.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: on ? AppColors.accent : AppColors.border, width: on ? 2 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: _busy ? null : () => _toggleSite(site),
          child: SizedBox(
            height: 88,
            child: Stack(children: [
              Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SiteIcon(site, size: 34),
                  const SizedBox(height: 8),
                  Text(tr(label), style: const TextStyle(fontSize: 12.5, color: AppColors.textStrong)),
                ]),
              ),
              Positioned(
                top: 4,
                right: 6,
                child: Icon(on ? Icons.check_circle : Icons.add, size: 16, color: on ? AppColors.accent : AppColors.textMuted),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// Filtros bloqueados até escolher a conta (aparecem apagados, com o aviso).
  Widget _lockedFilters(String hint) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        IgnorePointer(
          child: Opacity(opacity: 0.35, child: PrepFilterFields(filter: PrepFilter(), showColor: true, collapsible: true)),
        ),
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            const Icon(Icons.lock_outline, size: 16, color: AppColors.textMuted),
            const SizedBox(width: 8),
            Expanded(child: Text(tr(hint), style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted))),
          ]),
        ),
      ]);

  Widget _cardHeader(String site, String title) => Row(children: [
        SiteIcon(site, size: 22),
        const SizedBox(width: 10),
        Expanded(child: Text(tr(title), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
        IconButton(
          tooltip: tr('Tirar $title'),
          icon: const Icon(Icons.close, size: 20),
          onPressed: () => setState(() => _sites.remove(site)),
        ),
      ]);

  Widget _accountCard(String site) {
    final li = site == 'lichess';
    final label = li ? 'Lichess' : 'Chess.com';
    final other = li ? 'chesscom' : 'lichess';
    final otherOpen = _sites.contains(other) && _isVerified(other);
    return Panel(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _cardHeader(site, label),
        AccountField(
          site: site,
          label: tr('Usuário no $label'),
          controller: li ? _lichess : _chesscom,
          onVerified: (u) => setState(() => _verified.add('$site:${u.toLowerCase()}')),
        ),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: Text(tr('O que baixar do $label'),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
          ),
          if (otherOpen && _isVerified(site))
            TextButton.icon(
              onPressed: () => setState(() {
                if (li) {
                  _fl = _fc.copy();
                } else {
                  _fc = _fl.copy();
                }
              }),
              icon: const Icon(Icons.content_copy, size: 15),
              label: Text(tr(li ? 'Igual ao Chess.com' : 'Igual ao Lichess')),
            ),
        ]),
        const SizedBox(height: 8),
        if (_isVerified(site))
          PrepFilterFields(
            filter: li ? _fl : _fc,
            showColor: true,
            collapsible: true,
            onChanged: (_) => setState(() {}),
          )
        else
          _lockedFilters('Escolha a conta na lista para liberar os filtros.'),
      ]),
    );
  }

  Widget _fideCard() {
    final p = _fide;
    return Panel(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _cardHeader('otb', 'Jogador FIDE'),
        if (p != null)
          Material(
            color: AppColors.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
            child: ListTile(
              title: Text(p.name, style: const TextStyle(color: AppColors.textStrong, fontWeight: FontWeight.w600)),
              subtitle: Text(tr('FIDE ${p.id} · ${p.ratingsLine}'), maxLines: 2),
              trailing: TextButton(onPressed: _pickFide, child: Text(tr('Trocar'))),
            ),
          ),
        const SizedBox(height: 6),
        Text(tr('O app procura os torneios dele pelo ID FIDE no chess-results e nas transmissões do Lichess. No chess-results também entram torneios em que ele aparece só pelo nome (sem ID), desde que o nome bata e não haja outro ID. Nem todo torneio vale rating FIDE.'),
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        const SizedBox(height: 14),
        Text(tr('O que baixar dos torneios'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
        const SizedBox(height: 8),
        PrepFilterFields(filter: _fo, showColor: true, otb: true, collapsible: true, onChanged: (_) => setState(() {})),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _name.text.trim().isNotEmpty && _sites.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Preparar contra oponente'))),
      body: ListView(
        padding: const EdgeInsets.only(top: 12, bottom: 32),
        children: [
          Panel(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LabeledField(
                  label: tr('Nome do oponente'),
                  controller: _name,
                  hint: tr('Ex.: João Silva'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 14),
                Text(tr('Onde ele joga? (toque para adicionar; pode ser mais de um)'),
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                const SizedBox(height: 6),
                Row(children: [
                  _siteButton('lichess', 'Lichess'),
                  const SizedBox(width: 10),
                  _siteButton('chesscom', 'Chess.com'),
                  const SizedBox(width: 10),
                  _siteButton('otb', 'FIDE'),
                ]),
                if (_sites.isEmpty) ...[
                  const SizedBox(height: 16),
                  Row(children: [
                    const Icon(Icons.lock_outline, size: 16, color: AppColors.textMuted),
                    const SizedBox(width: 6),
                    Text(tr('O que baixar'),
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textMuted)),
                  ]),
                  const SizedBox(height: 8),
                  _lockedFilters('Escolha onde ele joga para liberar os filtros.'),
                ],
              ],
            ),
          ),
          for (final site in _sites)
            if (site == 'otb') _fideCard() else _accountCard(site),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: FilledButton.icon(
              onPressed: _busy || !ready ? null : _create,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              icon: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.track_changes),
              label: Text(tr(_busy ? 'Conferindo as contas…' : 'Criar e baixar partidas')),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Text(
              tr('Antes de criar, o app confere se cada conta existe e mostra o perfil para você confirmar. '
                  'Cada conta vira uma pasta especial (só leitura) com o próprio filtro e as vistas Brancas e Pretas. '
                  'O download é em segundo plano e sem limite. Depois dá para adicionar mais contas, trocar um '
                  'usuário digitado errado ou remover uma conta.'),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// Confere a conta e pergunta "É este jogador?". Sem internet, pergunta se cria mesmo assim.
Future<bool> confirmAccount(BuildContext context, String site, String user) async {
  String? summary;
  AccountError? error;
  try {
    summary = await verifyAccount(site, user);
  } on AccountError catch (e) {
    error = e;
  }
  if (!context.mounted) return false;
  if (error != null && !error.offline) {
    toast(context, tr('${siteLabel(site)}: ${error.message} Confira o nome de usuário.'), important: true);
    return false;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(error == null ? 'É este jogador?' : 'Sem conexão')),
      content: Text(tr(error == null
          ? '${siteLabel(site)}\n$summary'
          : 'Não deu para conferir "$user" no ${siteLabel(site)}. Adicionar mesmo assim?')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(error == null ? 'Não' : 'Cancelar'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(error == null ? 'Sim, é ele' : 'Adicionar'))),
      ],
    ),
  );
  return ok == true;
}

/// "+ Adicionar conta" num oponente.
Future<bool> addSourceFlow(BuildContext context, Folder opponent) async {
  final site = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(tr('Adicionar conta de…'), style: TextStyle(fontSize: 16)),
        ),
        ListTile(leading: const SiteIcon('lichess'), title: Text(tr('Lichess')), onTap: () => Navigator.pop(ctx, 'lichess')),
        ListTile(leading: const SiteIcon('chesscom'), title: Text(tr('Chess.com')), onTap: () => Navigator.pop(ctx, 'chesscom')),
        ListTile(
          leading: const SiteIcon('otb'),
          title: Text(tr('FIDE')),
          subtitle: Text(tr('Transmissões do Lichess e PGNs de torneios')),
          onTap: () => Navigator.pop(ctx, 'otb'),
        ),
      ]),
    ),
  );
  if (site == null || !context.mounted) return false;
  if (site == 'otb') return _addOtb(context, opponent);
  final user = await askText(context, title: tr('Usuário no ${siteLabel(site)}'), confirm: tr('Conferir'));
  if (user == null || user.trim().isEmpty || !context.mounted) return false;
  final existing = await sourcesOf(opponent);
  if (existing.any((s) => SourceInfo.of(s)!.site == site && SourceInfo.of(s)!.user.toLowerCase() == user.trim().toLowerCase())) {
    if (context.mounted) toast(context, tr('Essa conta já está neste oponente.'), important: true);
    return false;
  }
  if (!context.mounted || !await confirmAccount(context, site, user.trim())) return false;
  // começa com o filtro de outra conta, se houver
  final base = existing.isEmpty ? PrepFilter() : sourceFilter(existing.first);
  if (!context.mounted) return false;
  final filter = await editPrepFilter(context, base,
          title: tr('Filtro do ${siteLabel(site)}'), showColor: true) ??
      base;
  final s = await addSource(opponent, site, user.trim(), filter);
  PrepDownloads.instance.start(s);
  return true;
}

/// Fonte presencial: usa a ficha FIDE do oponente (ou pede para vincular uma).
Future<bool> _addOtb(BuildContext context, Folder opponent) async {
  var p = folderFide(opponent);
  if (p == null) {
    p = await pickFidePlayer(context, initialQuery: opponent.name);
    if (p == null || !context.mounted) return false;
    setFolderFide(opponent, p);
    await LibraryDb.instance.updateFolder(opponent);
  }
  final existing = await sourcesOf(opponent);
  if (existing.any((s) => SourceInfo.of(s)!.isOtb && SourceInfo.of(s)!.user == '${p!.id}')) {
    if (context.mounted) toast(context, tr('Este oponente já tem a fonte FIDE.'), important: true);
    return false;
  }
  await addOtbSource(opponent, p!, PrepFilter());
  if (context.mounted) {
    toast(context, tr('Fonte FIDE criada: o app procura os torneios dele sozinho; dá para acrescentar transmissões ou um PGN na fonte.'), important: true);
  }
  return true;
}

/// "Trocar usuário" numa fonte: confere a conta nova, apaga as partidas da antiga e baixa de novo.
Future<bool> changeUserFlow(BuildContext context, Folder source) async {
  final info = SourceInfo.of(source)!;
  final user = await askText(context,
      title: tr('Trocar usuário do ${info.label}'), initial: info.user, confirm: tr('Conferir'));
  if (user == null || user.trim().isEmpty || user.trim() == info.user || !context.mounted) return false;
  if (!await confirmAccount(context, info.site, user.trim()) || !context.mounted) return false;
  final n = (await LibraryDb.instance.gamesDeep(source.id!)).length;
  if (!context.mounted) return false;
  if (n > 0 &&
      !await confirm(context, 'Trocar para "${user.trim()}"?',
          'As $n partida(s) baixadas de "${info.user}" serão apagadas e as da conta nova serão baixadas.')) {
    return false;
  }
  await changeSourceUser(source, user.trim());
  PrepDownloads.instance.start(source);
  return true;
}

/// Edita o filtro de download de uma fonte ("igual ao" das outras contas do oponente).
Future<bool> editSourceFilter(BuildContext context, Folder source) async {
  final info = SourceInfo.of(source)!;
  final others = source.parentId == null
      ? <Folder>[]
      : (await LibraryDb.instance.subfolders(source.parentId))
          .map((e) => e.folder)
          .where((f) => f.kind == 'source' && f.id != source.id)
          .toList();
  if (!context.mounted) return false;
  final other = others.isEmpty ? null : others.first;
  final nf = await editPrepFilter(
    context,
    sourceFilter(source),
    title: tr('Filtro do ${info.label}'),
    showColor: true,
    otb: info.isOtb,
    copyLabel: other == null ? null : 'Igual ao ${other.name}',
    copyFrom: other == null ? null : sourceFilter(other),
  );
  if (nf == null) return false;
  setSourceFilter(source, nf);
  await LibraryDb.instance.updateFolder(source);
  return true;
}

/// Abre um tabuleiro vazio com a árvore da pasta (lances, % e resultados de cada posição).
/// A árvore é só leitura; o que você joga ali é um rascunho seu.
Future<void> openTreeOnBoard(BuildContext context, Folder f, String color) async {
  final scope = await viewScope(f); // a cor vale para o filtro de ver do oponente
  final filter = folderFilter(scope)..color = color;
  setFolderFilter(scope, filter);
  await LibraryDb.instance.updateFolder(scope);
  AppSettings.instance.treeFolderId = f.id;
  if (!context.mounted) return;
  HomeShell.openDraft(context, '', mode: 'tree:${f.id}');
}

/// Edita o filtro salvo na pasta.
Future<bool> editFolderFilter(BuildContext context, Folder f) async {
  final nf = await editPrepFilter(context, folderFilter(f));
  if (nf == null) return false;
  setFolderFilter(f, nf);
  await LibraryDb.instance.updateFolder(f);
  return true;
}

/// Cor de destaque usada na pasta de oponentes.
const opponentColor = AppColors.loss;
