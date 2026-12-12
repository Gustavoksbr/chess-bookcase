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
  bool _busy = false;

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
    final cc = _chesscom.text.trim(), li = _lichess.text.trim();
    if (name.isEmpty || (cc.isEmpty && li.isEmpty && _fide == null)) {
      toast(context, tr('Preencha o nome e pelo menos um usuário ou o jogador FIDE.'), important: true);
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
      if (cc.isNotEmpty) await addSource(f, 'chesscom', cc, _fc);
      if (li.isNotEmpty) await addSource(f, 'lichess', li, _fl);
      Folder? otb;
      if (_fide != null) {
        setFolderFide(f, _fide);
        await LibraryDb.instance.updateFolder(f);
        otb = await addOtbSource(f, _fide!, _fo);
      }
      if (cc.isNotEmpty || li.isNotEmpty) PrepDownloads.instance.start(f);
      // presencial: as transmissões e os PGNs ficam para depois, no cartão da fonte
      if (otb != null && mounted) {
        toast(context, tr('Presencial criado: escolha transmissões ou importe um PGN na fonte Presencial.'), important: true);
      }
      if (mounted) Navigator.of(context).pop<Object>(f.id);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _filterButton(String site, PrepFilter value, PrepFilter other, String copyLabel,
      ValueChanged<PrepFilter> onChanged) {
    return OutlinedButton.icon(
      onPressed: () async {
        final f = await editPrepFilter(context, value,
            title: tr('Filtro do $site'), showColor: true, copyLabel: copyLabel, copyFrom: other);
        if (f != null) onChanged(f);
      },
      icon: const Icon(Icons.filter_list),
      label: Text(tr('$site: ${value.summary(withColor: true)}'), maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Preparar contra oponente'))),
      body: ListView(
        padding: const EdgeInsets.only(top: 12, bottom: 32),
        children: [
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LabeledField(label: tr('Nome do oponente'), controller: _name, hint: tr('Ex.: João Silva')),
                const SizedBox(height: 12),
                AccountField(
                  site: 'chesscom',
                  label: tr('Usuário no Chess.com (opcional)'),
                  controller: _chesscom,
                  onVerified: (u) => _verified.add('chesscom:${u.toLowerCase()}'),
                ),
                const SizedBox(height: 12),
                AccountField(
                  site: 'lichess',
                  label: tr('Usuário no Lichess (opcional)'),
                  controller: _lichess,
                  onVerified: (u) => _verified.add('lichess:${u.toLowerCase()}'),
                ),
                const SizedBox(height: 12),
                Text(tr('Jogador FIDE (opcional)'), style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                const SizedBox(height: 4),
                OutlinedButton.icon(
                  onPressed: _pickFide,
                  icon: const Icon(Icons.badge_outlined),
                  label: Text(
                    tr(_fide == null ? 'Vincular jogador FIDE' : '${_fide!.name} · FIDE ${_fide!.id}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_fide != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(tr('${_fide!.ratingsLine}\nCria a fonte Presencial (transmissões e PGNs de torneios).'),
                        style: const TextStyle(fontSize: 12)),
                  ),
                const SizedBox(height: 16),
                Text(tr('O que baixar de cada fonte'), style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
                const SizedBox(height: 4),
                _filterButton('Chess.com', _fc, _fl, 'Igual ao Lichess', (f) => setState(() => _fc = f)),
                const SizedBox(height: 8),
                _filterButton('Lichess', _fl, _fc, 'Igual ao Chess.com', (f) => setState(() => _fl = f)),
                if (_fide != null) ...[
                  const SizedBox(height: 8),
                  _filterButton('Presencial', _fo, _fl, 'Igual ao Lichess', (f) => setState(() => _fo = f)),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _create,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                  icon: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.track_changes),
                  label: Text(tr(_busy ? 'Conferindo as contas…' : 'Criar e baixar partidas')),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Text(
              tr('Antes de criar, o app confere se cada conta existe e mostra o perfil para você confirmar. '
              'Com o jogador FIDE, entram também a ficha (rating) e as partidas presenciais. '
              'Cada conta vira uma pasta especial (só leitura) com o próprio filtro e as vistas Brancas e Pretas. '
              'O download é em segundo plano e sem limite. Depois dá para adicionar mais contas, trocar um '
              'usuário digitado errado ou remover uma conta.'),
              style: TextStyle(fontSize: 12),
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
        ListTile(leading: const Icon(Icons.bolt), title: Text(tr('Chess.com')), onTap: () => Navigator.pop(ctx, 'chesscom')),
        ListTile(leading: const Icon(Icons.bolt), title: Text(tr('Lichess')), onTap: () => Navigator.pop(ctx, 'lichess')),
        ListTile(
          leading: const Icon(Icons.event_seat_outlined),
          title: Text(tr('Presencial (FIDE)')),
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
    if (context.mounted) toast(context, tr('Este oponente já tem a fonte presencial.'), important: true);
    return false;
  }
  await addOtbSource(opponent, p!, PrepFilter());
  if (context.mounted) {
    toast(context, tr('Presencial criado: escolha transmissões ou importe um PGN na fonte Presencial.'), important: true);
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
