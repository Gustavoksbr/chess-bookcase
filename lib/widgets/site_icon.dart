import 'package:flutter/material.dart';

import '../theme.dart';

/// Ícones dos sites de xadrez: Lichess, Chess.com e FIDE (presencial).
/// Lichess e Chess.com vêm do Simple Icons (CC0); o da FIDE é o logo da federação.
const chesscomGreen = Color(0xFF81B64C);

class SiteIcon extends StatelessWidget {
  const SiteIcon(this.site, {super.key, this.size = 24, this.color});

  /// 'lichess', 'chesscom', 'otb'/'fide' ou 'chessresults'.
  final String site;
  final double size;

  /// Cor do desenho (só Lichess e Chess.com; a FIDE fica com as cores dela).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    switch (site) {
      case 'lichess':
        return Image.asset('assets/icon/sites/lichess.png',
            width: size, height: size, color: color ?? AppColors.textStrong, semanticLabel: 'Lichess');
      case 'chesscom':
        return Image.asset('assets/icon/sites/chesscom.png',
            width: size, height: size, color: color ?? chesscomGreen, semanticLabel: 'Chess.com');
      case 'chessresults':
        return ClipRRect(
          borderRadius: BorderRadius.circular(size * 0.16),
          child: Image.asset('assets/icon/sites/chessresults.png', width: size, height: size, semanticLabel: 'chess-results'),
        );
      case 'otb':
      case 'fide':
        return SizedBox(
          width: size,
          height: size,
          child: Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(size * 0.12),
              child: Image.asset('assets/icon/sites/fide.png', width: size, fit: BoxFit.contain, semanticLabel: 'FIDE'),
            ),
          ),
        );
      default:
        return Icon(Icons.public, size: size, color: color ?? AppColors.textMuted);
    }
  }
}

/// Fileira pequena de ícones (ex.: as fontes de um oponente na biblioteca).
class SiteIconRow extends StatelessWidget {
  const SiteIconRow(this.sites, {super.key, this.size = 18});
  final List<String> sites;
  final double size;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (final s in sites) ...[
          const SizedBox(width: 6),
          SiteIcon(s, size: size),
        ],
      ]);
}
