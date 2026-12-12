import 'dart:math' as math;

import 'package:chessground/chessground.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../i18n.dart';

/// Editor de posição (como lichess.org/editor). Devolve o FEN montado.
class BoardEditorScreen extends StatefulWidget {
  const BoardEditorScreen({super.key, this.initialFen, this.confirmLabel = 'Começar'});
  final String? initialFen;
  final String confirmLabel;

  @override
  State<BoardEditorScreen> createState() => _BoardEditorScreenState();
}

class _BoardEditorScreenState extends State<BoardEditorScreen> {
  late Pieces _pieces;
  Side _turn = Side.white;
  Side _orientation = Side.white;
  bool _wK = true, _wQ = true, _bK = true, _bQ = true;

  final _fenCtrl = TextEditingController();
  String? _fenError;

  void _onFenTyped(String text) {
    final t = text.trim();
    try {
      final setup = Setup.parseFen(t);
      setState(() {
        _pieces = readFen(t.split(' ').first);
        _turn = setup.turn;
        final c = setup.castlingRights;
        _wK = c.has(Square.h1);
        _wQ = c.has(Square.a1);
        _bK = c.has(Square.h8);
        _bQ = c.has(Square.a8);
        _fenError = null;
      });
    } catch (_) {
      setState(() => _fenError = 'FEN inválido: o tabuleiro mostra a última posição válida.');
    }
  }

  /// Ferramenta escolhida na paleta: uma peça, 'eraser' (null + _erase) ou nada (arrastar).
  Piece? _tool;
  bool _erase = false;

  @override
  void initState() {
    super.initState();
    _loadFen(widget.initialFen ?? kInitialFEN);
    _fenCtrl.text = _fen;
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    // tabuleiro mudou (fora do campo de texto) → o FEN acompanha
    if (!_typing) {
      _fenError = null;
      final f = _fen;
      if (_fenCtrl.text.trim() != f) _fenCtrl.text = f;
    }
  }

  bool _typing = false;

  void _loadFen(String fen) {
    try {
      final setup = Setup.parseFen(fen.trim());
      _pieces = readFen(fen.trim().split(' ').first);
      _turn = setup.turn;
      final c = setup.castlingRights;
      _wK = c.has(Square.h1);
      _wQ = c.has(Square.a1);
      _bK = c.has(Square.h8);
      _bQ = c.has(Square.a8);
    } catch (_) {
      _pieces = readFen(kInitialBoardFEN);
    }
  }

  bool _at(Square sq, Role role, Side side) {
    final p = _pieces[sq];
    return p != null && p.role == role && p.color == side;
  }

  String get _fen {
    final board = writeFen(_pieces);
    var castling = '';
    final wKing = _at(Square.e1, Role.king, Side.white);
    final bKing = _at(Square.e8, Role.king, Side.black);
    if (_wK && wKing && _at(Square.h1, Role.rook, Side.white)) castling += 'K';
    if (_wQ && wKing && _at(Square.a1, Role.rook, Side.white)) castling += 'Q';
    if (_bK && bKing && _at(Square.h8, Role.rook, Side.black)) castling += 'k';
    if (_bQ && bKing && _at(Square.a8, Role.rook, Side.black)) castling += 'q';
    return '$board ${_turn == Side.white ? 'w' : 'b'} ${castling.isEmpty ? '-' : castling} - 0 1';
  }

  String? get _problem {
    try {
      Chess.fromSetup(Setup.parseFen(_fen));
      return null;
    } on PositionSetupException catch (e) {
      return switch (e.cause) {
        IllegalSetupCause.kings => 'Cada lado precisa de exatamente um rei.',
        IllegalSetupCause.pawnsOnBackrank => 'Peões não podem ficar na primeira ou na última fileira.',
        IllegalSetupCause.oppositeCheck => 'O rei de quem não joga está em xeque.',
        IllegalSetupCause.impossibleCheck => 'Xeque impossível nesta posição.',
        IllegalSetupCause.empty => 'O tabuleiro está vazio.',
        _ => 'Posição inválida.',
      };
    } catch (_) {
      return 'Posição inválida.';
    }
  }

  void _edit(Square sq) {
    setState(() {
      if (_erase) {
        _pieces.remove(sq);
      } else if (_tool != null) {
        final cur = _pieces[sq];
        if (cur != null && cur.role == _tool!.role && cur.color == _tool!.color) {
          _pieces.remove(sq); // tocar de novo na mesma peça tira ela
        } else {
          _pieces[sq] = _tool!;
        }
      }
    });
  }

  Widget _paletteRow(Side side) {
    Widget cell(Piece p) {
      final selected = !_erase && _tool != null && _tool!.role == p.role && _tool!.color == p.color;
      return Expanded(
        child: InkWell(
          onTap: () => setState(() {
            _erase = false;
            _tool = selected ? null : p;
          }),
          child: Container(
            height: 48,
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: selected ? AppColors.accent.withValues(alpha: 0.35) : AppColors.surface2,
              borderRadius: BorderRadius.circular(6),
            ),
            padding: const EdgeInsets.all(4),
            child: Image(image: AppSettings.instance.pieceSet.assets[p.kind]!),
          ),
        ),
      );
    }

    return Row(children: [
      for (final r in [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn])
        cell(Piece(color: side, role: r)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    final editing = _erase || _tool != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Montar posição')),
        actions: [
          IconButton(
            tooltip: tr('Virar tabuleiro'),
            icon: const Icon(Icons.swap_vert),
            onPressed: () => setState(() => _orientation = _orientation.opposite),
          ),
        ],
      ),
      body: LayoutBuilder(builder: (context, c) {
        // o tabuleiro tem prioridade; o resto rola abaixo dele
        final size = math.min(c.maxWidth, c.maxHeight - 120).clamp(200.0, c.maxWidth).toDouble();
        return ListView(
          children: [
            _paletteRow(_orientation.opposite),
            Center(
              child: ChessboardEditor(
                size: size,
                orientation: _orientation,
                pieces: _pieces,
                pointerMode: editing ? EditorPointerMode.edit : EditorPointerMode.drag,
                settings: ChessboardSettings(
                  colorScheme: AppSettings.instance.boardTheme,
                  pieceAssets: AppSettings.instance.pieceSet.assets,
                  enableCoordinates: true,
                ),
                onEditedSquare: _edit,
                onDroppedPiece: (origin, dest, piece) => setState(() {
                  if (origin != null) _pieces.remove(origin);
                  _pieces[dest] = piece;
                }),
                onDiscardedPiece: (sq) => setState(() => _pieces.remove(sq)),
              ),
            ),
            _paletteRow(_orientation),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                ChoiceChip(
                  avatar: const Icon(Icons.auto_fix_normal, size: 16),
                  label: Text(tr('Borracha')),
                  selected: _erase,
                  onSelected: (v) => setState(() {
                    _erase = v;
                    _tool = null;
                  }),
                ),
                ChoiceChip(
                  avatar: const Icon(Icons.open_with, size: 16),
                  label: Text(tr('Arrastar')),
                  selected: !editing,
                  onSelected: (_) => setState(() {
                    _erase = false;
                    _tool = null;
                  }),
                ),
                ActionChip(
                    label: Text(tr('Posição inicial')),
                    onPressed: () => setState(() {
                          _loadFen(kInitialFEN);
                          _fenError = null;
                        })),
                ActionChip(
                    label: Text(tr('Limpar')),
                    onPressed: () => setState(() {
                          _pieces = {};
                          _fenError = null;
                        })),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: SegmentedButton<Side>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: Side.white, label: Text(tr('Brancas jogam'))),
                  ButtonSegment(value: Side.black, label: Text(tr('Pretas jogam'))),
                ],
                selected: {_turn},
                onSelectionChanged: (v) => setState(() => _turn = v.first),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
              child: Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Padding(padding: EdgeInsets.only(left: 4, right: 4), child: Text(tr('Roques:'))),
                FilterChip(label: const Text('O-O ♔'), selected: _wK, onSelected: (v) => setState(() => _wK = v)),
                FilterChip(label: const Text('O-O-O ♔'), selected: _wQ, onSelected: (v) => setState(() => _wQ = v)),
                FilterChip(label: const Text('O-O ♚'), selected: _bK, onSelected: (v) => setState(() => _bK = v)),
                FilterChip(label: const Text('O-O-O ♚'), selected: _bQ, onSelected: (v) => setState(() => _bQ = v)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Focus(
                onFocusChange: (f) {
                  _typing = f;
                  if (!f && _fenError == null) setState(() => _fenCtrl.text = _fen);
                },
                child: TextField(
                  controller: _fenCtrl,
                  onChanged: _onFenTyped,
                  autocorrect: false,
                  enableSuggestions: false,
                  maxLines: 2,
                  minLines: 1,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                  decoration: InputDecoration(
                    labelText: tr('FEN (cole ou edite: o tabuleiro acompanha)'),
                    errorText: _fenError,
                    suffixIcon: IconButton(
                      tooltip: tr('Copiar FEN'),
                      icon: const Icon(Icons.copy, size: 18),
                      onPressed: () => Clipboard.setData(ClipboardData(text: _fen)),
                    ),
                  ),
                ),
              ),
            ),
            if (problem != null && _fenError == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: Text(tr(problem), style: const TextStyle(color: AppColors.loss, fontSize: 13)),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton(
                onPressed: problem != null || _fenError != null ? null : () => Navigator.pop(context, _fen),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                child: Text(tr(widget.confirmLabel)),
              ),
            ),
          ],
        );
      }),
    );
  }
}
