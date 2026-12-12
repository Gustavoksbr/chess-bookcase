import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/material.dart';

import '../chess/move_tree.dart';
import '../theme.dart';
import '../i18n.dart';

const _values = {Role.pawn: 1, Role.knight: 3, Role.bishop: 3, Role.rook: 5, Role.queen: 9};

final _clkRe = RegExp(r'\[%clk\s+(\d+):(\d{1,2}):(\d{1,2}(?:\.\d+)?)\]');

/// Tempo restante gravado no comentário do lance ([%clk 0:03:12]), em segundos.
double? clockOf(MoveNode node) {
  for (final c in node.comments) {
    final m = _clkRe.firstMatch(c);
    if (m != null) {
      return int.parse(m.group(1)!) * 3600 + int.parse(m.group(2)!) * 60 + double.parse(m.group(3)!);
    }
  }
  return null;
}

String formatClock(double s) {
  final t = s.floor();
  final h = t ~/ 3600, m = (t % 3600) ~/ 60, sec = t % 60;
  final mm = h > 0 ? m.toString().padLeft(2, '0') : '$m';
  final base = '${h > 0 ? '$h:' : ''}$mm:${sec.toString().padLeft(2, '0')}';
  return s < 10 ? '$base.${((s - t) * 10).floor()}' : base;
}

/// Relógio de cada lado na posição [node]: o último [%clk] de cada um até ali.
(double?, double?) clocksAt(MoveNode node) {
  double? white, black;
  MoveNode? n = node;
  while (n != null && n.move != null && (white == null || black == null)) {
    final c = clockOf(n);
    if (c != null) {
      if (n.isWhiteMove) {
        white ??= c;
      } else {
        black ??= c;
      }
    }
    n = n.parent;
  }
  return (white, black);
}

/// Faixa com nome, rating, material e relógio de um lado (acima ou abaixo do tabuleiro).
class PlayerBar extends StatelessWidget {
  const PlayerBar({
    super.key,
    required this.side,
    required this.position,
    required this.name,
    required this.rating,
    required this.clock,
    required this.showName,
    required this.showMaterial,
    required this.pieceAssets,
  });

  final Side side;
  final Position position;
  final String name;
  final String rating;
  final double? clock;
  final bool showName;
  final bool showMaterial;
  final PieceAssets pieceAssets;

  @override
  Widget build(BuildContext context) {
    final board = position.board;
    // peças que este lado tem a mais (= capturou a mais), como no Lichess
    final up = <Role, int>{};
    var score = 0;
    for (final r in _values.keys) {
      final d = board.piecesOf(side, r).size - board.piecesOf(side.opposite, r).size;
      if (d > 0) up[r] = d;
      score += d * _values[r]!;
    }
    final toMove = position.turn == side;
    return SizedBox(
      height: 24,
      child: Row(children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: side == Side.white ? Colors.white : Colors.black,
            border: Border.all(color: AppColors.textMuted, width: 0.8),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        if (showName)
          Flexible(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: name, style: const TextStyle(color: AppColors.textStrong)),
                if (rating.isNotEmpty && rating != '?')
                  TextSpan(text: ' $rating', style: const TextStyle(color: AppColors.textMuted)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        if (showMaterial) ...[
          const SizedBox(width: 6),
          for (final e in up.entries)
            for (var i = 0; i < e.value; i++)
              Image(
                image: pieceAssets[Piece(color: side.opposite, role: e.key).kind]!,
                width: 15,
                height: 15,
              ),
          if (score > 0)
            Padding(
              padding: const EdgeInsets.only(left: 3),
              child: Text(tr('+$score'), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
            ),
        ],
        const Spacer(),
        if (clock != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: toMove ? AppColors.textStrong.withValues(alpha: 0.9) : Colors.transparent,
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(
              tr(formatClock(clock!)),
              style: TextStyle(
                fontSize: 12.5,
                fontFeatures: const [FontFeature.tabularFigures()],
                fontWeight: FontWeight.w600,
                color: toMove ? AppColors.background : AppColors.textMuted,
              ),
            ),
          ),
      ]),
    );
  }
}
