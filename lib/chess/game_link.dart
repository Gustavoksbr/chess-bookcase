import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db/models.dart';
import '../widgets/common.dart';
import '../i18n.dart';

/// Link da partida no site de origem (Chess.com, Lichess, transmissão...),
/// tirado do que já vem no PGN: Link, GameURL, Site (quando é endereço) ou ChapterURL.
Uri? gameLink(GameRecord g) {
  for (final v in [g.header('Link'), g.header('GameURL'), g.site, g.header('ChapterURL')]) {
    final s = (v ?? '').trim();
    if (!s.startsWith('http://') && !s.startsWith('https://')) continue;
    final u = Uri.tryParse(s);
    if (u != null && u.host.isNotEmpty) return u;
  }
  return null;
}

String gameLinkLabel(Uri u) {
  final h = u.host;
  if (h.contains('chess.com')) return 'Ver no Chess.com';
  if (h.contains('lichess.org')) return u.path.startsWith('/broadcast') ? 'Ver a transmissão' : 'Ver no Lichess';
  if (h.contains('chess-results')) return 'Ver o torneio';
  return 'Ver no site';
}

Future<void> openGameLink(BuildContext context, Uri u) async {
  final ok = await launchUrl(u, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) toast(context, tr('Não consegui abrir o navegador.'), important: true);
}
