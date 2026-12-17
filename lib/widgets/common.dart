import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../chess/pgn_io.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../prep/opponents.dart' show PrepDownloads, SourceInfo, sourcesOf;
import 'site_icon.dart';
import '../settings.dart';
import '../theme.dart';
import '../i18n.dart';

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.label, {super.key, this.trailing, this.padding});
  final String label;
  final Widget? trailing;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding ?? const EdgeInsets.fromLTRB(16, 18, 8, 6),
      child: Row(
        children: [
          Expanded(child: Text(tr(label).toUpperCase(), style: sectionLabelStyle)),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(14), this.margin});
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets? margin;

  @override
  Widget build(BuildContext context) {
    // Material (e não um Container colorido) para que ListTiles dentro
    // do painel mostrem o efeito de toque.
    return Padding(
      padding: margin ?? const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: AppColors.border),
          borderRadius: BorderRadius.circular(6),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

Color resultColor(GameRecord g) {
  final s = g.myScore;
  if (s == null) return AppColors.surface2;
  if (s == 1) return AppColors.good;
  if (s == 0) return AppColors.loss;
  return AppColors.textMuted;
}

class ResultChip extends StatelessWidget {
  const ResultChip(this.game, {super.key});
  final GameRecord game;

  @override
  Widget build(BuildContext context) {
    final bg = resultColor(game);
    final neutral = game.myScore == null;
    return Container(
      constraints: const BoxConstraints(minWidth: 42),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(
        tr(displayResult(game.result)),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: neutral ? AppColors.textStrong : AppColors.background,
        ),
      ),
    );
  }
}

class ColorSwatchBox extends StatelessWidget {
  const ColorSwatchBox({super.key, required this.white, this.size = 10});
  final bool white;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: white ? const Color(0xFFF0F0F0) : const Color(0xFF111111),
          border: Border.all(color: AppColors.textFaint),
          borderRadius: BorderRadius.circular(2),
        ),
      );
}

String gameSubtitle(GameRecord g) {
  final parts = <String>[];
  if (g.opening.isNotEmpty) {
    parts.add(g.opening.split(':').first);
  }
  if (g.eco.isNotEmpty) parts.add(g.eco);
  if (g.plyCount > 0) parts.add('${(g.plyCount + 1) ~/ 2} lances');
  if (g.termination.isNotEmpty) parts.add(g.termination);
  if (parts.isEmpty && g.date.isNotEmpty) parts.add(displayDate(g.date));
  if (parts.isEmpty) parts.add('Sem lances ainda');
  return parts.join(' · ');
}

String playerWithElo(String name, String elo, String fallback) {
  final n = name.isEmpty ? fallback : name;
  return elo.isEmpty ? n : '$n ($elo)';
}

class GameTile extends StatelessWidget {
  const GameTile({super.key, required this.game, required this.onTap, this.onLongPress, this.leading});
  final GameRecord game;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? leading;

  @override
  Widget build(BuildContext context) {
    final round = leading ?? (game.round.isEmpty ? '' : 'R${game.round}');
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        constraints: const BoxConstraints(minHeight: 62),
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.divider))),
        child: Row(
          children: [
            if (round.isNotEmpty)
              SizedBox(
                width: 34,
                child: Text(tr(round),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted)),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _playerRow(true, playerWithElo(game.white, game.whiteElo, 'Brancas')),
                  const SizedBox(height: 2),
                  _playerRow(false, playerWithElo(game.black, game.blackElo, 'Pretas')),
                  const SizedBox(height: 3),
                  Text(tr(gameSubtitle(game)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ResultChip(game),
          ],
        ),
      ),
    );
  }

  Widget _playerRow(bool white, String label) {
    final isMe = game.mySide == (white ? 'white' : 'black');
    return Row(
      children: [
        ColorSwatchBox(white: white),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            tr(label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              color: AppColors.textStrong,
              fontWeight: isMe ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ],
    );
  }
}

class FolderTile extends StatelessWidget {
  const FolderTile({super.key, required this.summary, required this.onTap, this.onLongPress, this.compact = false});
  final FolderSummary summary;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final f = summary.folder;
    final color = AppColors.folderColors[f.color % AppColors.folderColors.length];
    final icon = f.isOpponent ? Icons.track_changes : Icons.folder_outlined;
    // fonte de um oponente: o ícone do site (Lichess, Chess.com ou FIDE)
    final site = SourceInfo.of(f)?.site;
    final Widget iconW = site != null ? SiteIcon(site, size: 22) : Icon(icon, color: color, size: 22);
    final meta = <String>['${summary.gameCount} ${summary.gameCount == 1 ? 'partida' : 'partidas'}'];
    final dl = PrepDownloads.instance.stateOf(f.id!);
    if (dl != null && dl.running) meta[0] = 'Baixando… ${dl.added} nova(s)';
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        height: compact ? 52 : 64,
        padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.divider))),
        child: Row(
          children: [
            if (compact)
              iconW
            else
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: AppColors.surface2, borderRadius: BorderRadius.circular(8)),
                child: Center(child: iconW),
              ),
            const SizedBox(width: 14),
            Expanded(
              child: compact
                  ? Text(tr(f.name), style: const TextStyle(fontSize: 15, color: AppColors.textStrong))
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr(f.name),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.textStrong)),
                        const SizedBox(height: 2),
                        Text(tr(meta.join(' · ')), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                      ],
                    ),
            ),
            if (compact) Text(tr(meta.last), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            if (f.isOpponent) _OpponentSites(f),
            const Icon(Icons.chevron_right, color: AppColors.textFaint),
          ],
        ),
      ),
    );
  }
}

/// Ícones das fontes de um oponente (de onde vêm as partidas dele), ao lado do nome.
class _OpponentSites extends StatefulWidget {
  const _OpponentSites(this.folder);
  final Folder folder;

  static final _cache = <int, List<String>>{};
  static int _cacheGen = -1;

  @override
  State<_OpponentSites> createState() => _OpponentSitesState();
}

class _OpponentSitesState extends State<_OpponentSites> {
  List<String>? _sites;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_OpponentSites old) {
    super.didUpdateWidget(old);
    _load();
  }

  Future<void> _load() async {
    // a biblioteca mudou (fonte adicionada ou removida): esquece o que sabia
    final gen = LibraryDb.instance.changes.value;
    if (_OpponentSites._cacheGen != gen) {
      _OpponentSites._cache.clear();
      _OpponentSites._cacheGen = gen;
    }
    final id = widget.folder.id!;
    final cached = _OpponentSites._cache[id];
    if (cached != null) {
      if (_sites != cached) setState(() => _sites = cached);
      return;
    }
    final sites = <String>[];
    for (final s in await sourcesOf(widget.folder)) {
      final site = SourceInfo.of(s)?.site ?? '';
      if (site.isNotEmpty && !sites.contains(site)) sites.add(site);
    }
    _OpponentSites._cache[id] = sites;
    if (mounted) setState(() => _sites = sites);
  }

  @override
  Widget build(BuildContext context) {
    final s = _sites;
    if (s == null || s.isEmpty) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(left: 6), child: SiteIconRow(s, size: 18));
  }
}

Future<String?> askText(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String confirm = 'Salvar',
  int maxLines = 1,
  int? maxLength,
  String? deleteLabel,
}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(title)),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        maxLines: maxLines,
        minLines: 1,
        maxLength: maxLength,
        maxLengthEnforcement: MaxLengthEnforcement.enforced,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: hint),
        // o contador aparece só depois que a pessoa começa a digitar
        buildCounter: maxLength == null
            ? null
            : (context, {required currentLength, required isFocused, maxLength}) => currentLength == 0
                ? null
                : Text('$currentLength/$maxLength',
                    style: TextStyle(
                        fontSize: 12,
                        color: currentLength >= maxLength! ? AppColors.loss : AppColors.textMuted)),
        onSubmitted: maxLines == 1 ? (v) => Navigator.pop(ctx, v.trim()) : null,
      ),
      actions: [
        if (deleteLabel != null)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppColors.loss),
            onPressed: () => Navigator.pop(ctx, ''),
            child: Text(tr(deleteLabel)),
          ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancelar'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: Text(tr(confirm))),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String message, {String action = 'Excluir'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr(title)),
      content: Text(tr(message)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: action == 'Excluir' ? AppColors.loss : null),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr(action)),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Mostra um aviso no topo da tela (para não cobrir o que se está tocando).
/// Avisos que não são [important] só aparecem se o usuário ligou "avisos rápidos".
void toast(BuildContext context, String msg, {bool important = false}) {
  if (!important && !AppSettings.instance.showNotices) return;
  final mq = MediaQuery.of(context);
  final bottom = mq.size.height - mq.padding.top - 140;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(tr(msg)),
      behavior: SnackBarBehavior.floating,
      duration: Duration(milliseconds: important ? 3500 : 1500),
      margin: EdgeInsets.fromLTRB(12, 0, 12, bottom > 80 ? bottom : 12),
      dismissDirection: DismissDirection.up,
    ));
}

/// Resultado da escolha de pasta: [id] nulo = raiz da biblioteca.
class FolderChoice {
  const FolderChoice(this.id);
  final int? id;
}

/// Mostra a árvore de pastas para o usuário escolher um destino.
Future<FolderChoice?> pickFolder(BuildContext context, {String title = 'Escolher pasta', int? excludeId}) async {
  final all = await LibraryDb.instance.allFolders();
  final byParent = <int?, List<Folder>>{};
  for (final f in all) {
    byParent.putIfAbsent(f.parentId, () => []).add(f);
  }
  final items = <(Folder, int)>[];
  void walk(int? parent, int depth) {
    for (final f in byParent[parent] ?? const <Folder>[]) {
      if (f.id == excludeId || f.kind == 'source') continue; // fontes são só leitura
      items.add((f, depth));
      walk(f.id, depth + 1);
    }
  }

  walk(null, 0);
  if (!context.mounted) return null;
  return showModalBottomSheet<FolderChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(tr(title), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
            ListTile(
              leading: const Icon(Icons.home_outlined),
              title: Text(tr('Biblioteca (sem pasta)')),
              onTap: () => Navigator.pop(ctx, const FolderChoice(null)),
            ),
            for (final (f, depth) in items)
              ListTile(
                contentPadding: EdgeInsets.only(left: 16.0 + depth * 20, right: 16),
                leading: Icon(Icons.folder_outlined,
                    color: AppColors.folderColors[f.color % AppColors.folderColors.length]),
                title: Text(f.name),
                onTap: () => Navigator.pop(ctx, FolderChoice(f.id)),
              ),
          ],
        ),
      ),
    ),
  );
}


/// Roda [task] com uma tela "Carregando…" que tem um X para cancelar.
/// A tela só aparece se demorar mais que um instante. Devolve null se cancelado.
Future<T?> withLoading<T>(BuildContext context, String label, Future<T> Function() task) async {
  final done = Completer<T?>();
  final nav = Navigator.of(context, rootNavigator: true);
  var shown = false;
  var closed = false;

  void cancel() {
    if (closed) return;
    closed = true;
    nav.pop();
    if (!done.isCompleted) done.complete(null);
  }

  final timer = Timer(const Duration(milliseconds: 250), () {
    if (done.isCompleted || !context.mounted) return;
    shown = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) cancel();
        },
        child: AlertDialog(
          contentPadding: const EdgeInsets.fromLTRB(20, 16, 8, 16),
          content: Row(children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: 16),
            Expanded(child: Text(tr(label), style: const TextStyle(fontSize: 14))),
            IconButton(tooltip: tr('Cancelar'), icon: const Icon(Icons.close), onPressed: cancel),
          ]),
        ),
      ),
    );
  });
  task().then((v) {
    if (!done.isCompleted) done.complete(v);
  }, onError: (Object e, StackTrace st) {
    if (!done.isCompleted) done.completeError(e, st);
  });
  try {
    return await done.future;
  } finally {
    timer.cancel();
    if (shown && !closed) {
      closed = true;
      nav.pop();
    }
  }
}

/// Botão "ordenar pastas" (vale para a biblioteca e para as subpastas).
class FolderSortButton extends StatelessWidget {
  const FolderSortButton({super.key, required this.onChanged});
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final cur = AppSettings.instance.folderListSort;
    return PopupMenuButton<String>(
      initialValue: cur,
      tooltip: tr('Ordenar pastas'),
      onSelected: (v) {
        AppSettings.instance.folderListSort = v;
        onChanged();
      },
      itemBuilder: (_) => [
        for (final e in folderSortLabels.entries) PopupMenuItem(value: e.key, child: Text(e.value)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(tr(folderSortLabels[cur] ?? ''), style: const TextStyle(color: AppColors.accent, fontSize: 13)),
          const Icon(Icons.expand_more, size: 18, color: AppColors.accent),
        ]),
      ),
    );
  }
}
