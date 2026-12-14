import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../chess/move_tree.dart';
import '../theme.dart';
import '../i18n.dart';

final _commandRe = RegExp(r'\[%[^\]]*\]');

String cleanComment(String c) => c.replaceAll(_commandRe, '').trim();

/// Lista de lances no estilo do Lichess: linha principal corrida,
/// variantes recuadas e comentários em verde.
class MoveList extends StatelessWidget {
  const MoveList({
    super.key,
    required this.tree,
    required this.current,
    required this.onTap,
    required this.onLongPress,
    this.currentKey,
    this.onCommentTap,
  });

  final MoveTree tree;
  final MoveNode current;
  final ValueChanged<MoveNode> onTap;
  final ValueChanged<MoveNode> onLongPress;
  final GlobalKey? currentKey;

  /// Toque num comentário: abre a edição do comentário daquele lance (raiz = comentário inicial).
  final ValueChanged<MoveNode>? onCommentTap;

  @override
  Widget build(BuildContext context) {
    final out = <Widget>[];
    for (final c in tree.gameComments.map(cleanComment).where((c) => c.isNotEmpty)) {
      out.add(Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: CommentText(
          text: c,
          fontSize: 13,
          onTap: onCommentTap == null ? null : () => onCommentTap!(tree.root),
        ),
      ));
    }
    final first = tree.root.mainChild;
    if (first == null) {
      out.add(Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(tr('Faça os lances no tabuleiro.'), style: TextStyle(color: AppColors.textFaint)),
      ));
    } else {
      out.addAll(_sequence(first, 0, isVariation: false));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: out);
  }

  List<Widget> _sequence(MoveNode firstMove, int depth, {required bool isVariation}) {
    final out = <Widget>[];
    var items = <Widget>[];
    var needNumber = true;

    void flush() {
      if (items.isEmpty) return;
      out.add(Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: items));
      items = <Widget>[];
    }

    MoveNode? n = firstMove;
    while (n != null) {
      final node = n;
      for (final c in node.startingComments.map(cleanComment).where((c) => c.isNotEmpty)) {
        items.add(_comment(c, depth, node));
        needNumber = true;
      }
      items.add(_chip(node, needNumber, depth));
      needNumber = false;
      for (final c in node.comments.map(cleanComment).where((c) => c.isNotEmpty)) {
        items.add(_comment(c, depth, node));
        needNumber = true;
      }
      final parent = node.parent!;
      final showSiblings = parent.children.length > 1 &&
          identical(parent.children.first, node) &&
          !(isVariation && identical(node, firstMove));
      if (showSiblings) {
        flush();
        for (final alt in parent.children.skip(1)) {
          out.add(_variation(alt, depth + 1));
        }
        needNumber = true;
      }
      n = node.mainChild;
    }
    flush();
    return out;
  }

  Widget _variation(MoveNode alt, int depth) {
    return Container(
      margin: EdgeInsets.only(left: depth <= 3 ? 8 : 0, top: 2, bottom: 2),
      padding: const EdgeInsets.only(left: 8),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: alt.draft ? AppColors.analysis : AppColors.border,
            width: 2,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: _sequence(alt, depth, isVariation: true),
      ),
    );
  }

  Widget _comment(String text, int depth, MoveNode node) => CommentText(
        text: text,
        fontSize: depth == 0 ? 14 : 13,
        onTap: onCommentTap == null ? null : () => onCommentTap!(node),
      );

  Widget _chip(MoveNode node, bool forceNumber, int depth) {
    final isCurrent = identical(node, current);
    final number = node.isWhiteMove ? '${node.moveNumber}.' : (forceNumber ? '${node.moveNumber}…' : '');
    final baseColor = node.draft
        ? AppColors.analysisLight
        : depth == 0
            ? AppColors.textStrong
            : AppColors.text;
    final fontSize = depth == 0 ? 15.0 : 13.5;
    return GestureDetector(
      key: isCurrent ? currentKey : null,
      onTap: () => onTap(node),
      onLongPress: () => onLongPress(node),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 1, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: isCurrent ? (node.draft ? AppColors.analysis : AppColors.accent) : null,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text.rich(
          TextSpan(children: [
            if (number.isNotEmpty)
              TextSpan(
                text: '$number ',
                style: TextStyle(color: isCurrent ? Colors.white70 : AppColors.textFaint),
              ),
            TextSpan(
              text: node.san,
              style: TextStyle(
                color: isCurrent ? (node.draft ? AppColors.background : Colors.white) : baseColor,
                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                fontStyle: node.draft && !isCurrent ? FontStyle.italic : FontStyle.normal,
              ),
            ),
            if (node.nags.isNotEmpty)
              TextSpan(
                text: node.nagSymbols,
                style: TextStyle(
                  color: isCurrent ? Colors.white : AppColors.analysis,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ]),
          style: TextStyle(fontSize: fontSize),
        ),
      ),
    );
  }
}

/// Comentário na lista de lances: curto aparece inteiro; longo aparece recolhido
/// com "… mais" (toque abre/fecha). Tocar no texto abre a edição.
class CommentText extends StatefulWidget {
  const CommentText({super.key, required this.text, this.fontSize = 13, this.onTap});

  /// A partir de quantos caracteres o comentário aparece recolhido.
  static const collapsedLength = 90;

  final String text;
  final double fontSize;
  final VoidCallback? onTap;

  @override
  State<CommentText> createState() => _CommentTextState();
}

class _CommentTextState extends State<CommentText> {
  bool _open = false;
  late final _toggle = TapGestureRecognizer()..onTap = () => setState(() => _open = !_open);

  @override
  void dispose() {
    _toggle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final long = text.length > CommentText.collapsedLength + 10;
    var shown = text;
    if (long && !_open) {
      // corta no fim de uma palavra
      final cut = text.lastIndexOf(' ', CommentText.collapsedLength);
      shown = text.substring(0, cut > 40 ? cut : CommentText.collapsedLength).trimRight();
    }
    final style = TextStyle(color: AppColors.comment, fontSize: widget.fontSize);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        child: Text.rich(
          TextSpan(style: style, children: [
            TextSpan(text: shown),
            if (long)
              TextSpan(
                text: _open ? '  ${tr('menos')}' : '… ${tr('mais')}',
                recognizer: _toggle,
                style: const TextStyle(color: AppColors.accent, fontWeight: FontWeight.w600),
              ),
          ]),
        ),
      ),
    );
  }
}
