import 'package:dartchess/dartchess.dart';

/// Um nó da árvore de lances. A raiz representa a posição inicial.
class MoveNode {
  MoveNode._({
    required this.parent,
    required this.position,
    required this.move,
    required this.san,
    List<String>? comments,
    List<String>? startingComments,
    List<int>? nags,
    this.draft = false,
  })  : comments = comments ?? [],
        startingComments = startingComments ?? [],
        nags = nags ?? [];

  factory MoveNode.root(Position position) =>
      MoveNode._(parent: null, position: position, move: null, san: '');

  MoveNode? parent;

  /// Posição DEPOIS do lance.
  final Position position;

  /// Lance que levou a este nó (nulo na raiz).
  final Move? move;
  final String san;
  List<String> comments;
  List<String> startingComments;
  List<int> nags;
  final List<MoveNode> children = [];

  /// Criado no modo análise e ainda não salvo.
  bool draft;

  bool get isRoot => parent == null;

  String get uci => move?.uci ?? '';

  /// Número do lance (para exibir "12." ou "12…").
  int get moveNumber => parent?.position.fullmoves ?? position.fullmoves;

  /// Verdadeiro se o lance foi das brancas.
  bool get isWhiteMove => parent?.position.turn == Side.white;

  MoveNode? get mainChild => children.isEmpty ? null : children.first;

  /// Verdadeiro se é o primeiro filho (continuação principal) do pai.
  bool get isMainContinuation => parent == null || identical(parent!.children.first, this);

  List<int> get path {
    final out = <int>[];
    MoveNode node = this;
    while (node.parent != null) {
      out.insert(0, node.parent!.children.indexOf(node));
      node = node.parent!;
    }
    return out;
  }

  /// Lista de nós da raiz até este (sem a raiz).
  List<MoveNode> get line {
    final out = <MoveNode>[];
    MoveNode? node = this;
    while (node != null && node.parent != null) {
      out.insert(0, node);
      node = node.parent;
    }
    return out;
  }

  String get nagSymbols => nags.map(nagSymbol).join();
}

String nagSymbol(int nag) => switch (nag) {
      1 => '!',
      2 => '?',
      3 => '!!',
      4 => '??',
      5 => '!?',
      6 => '?!',
      10 => '=',
      13 => '∞',
      14 => '⩲',
      15 => '⩱',
      16 => '±',
      17 => '∓',
      18 => '+−',
      19 => '−+',
      _ => '',
    };

/// Árvore de lances de uma partida, com variantes e comentários.
class MoveTree {
  MoveTree(this.root);

  factory MoveTree.fromFen(String? fen) {
    Position pos = Chess.initial;
    if (fen != null && fen.trim().isNotEmpty) {
      pos = Chess.fromSetup(Setup.parseFen(fen.trim()));
    }
    return MoveTree(MoveNode.root(pos));
  }

  final MoveNode root;

  /// Comentários do início da partida (antes do primeiro lance).
  List<String> gameComments = [];

  bool get customStart => root.position.fen != Chess.initial.fen;

  /// Monta a árvore a partir de um PGN (com ou sem cabeçalhos).
  static MoveTree fromPgn(String pgn, {String? fen}) {
    final game = PgnGame.parsePgn(pgn);
    var startFen = fen;
    if ((startFen == null || startFen.isEmpty) && game.headers['FEN'] != null) {
      startFen = game.headers['FEN'];
    }
    final tree = MoveTree.fromFen(startFen);
    tree.gameComments = List.of(game.comments);

    void walk(PgnNode<PgnNodeData> src, MoveNode dst) {
      for (final child in src.children) {
        final pos = dst.position;
        final move = pos.parseSan(child.data.san);
        if (move == null) continue;
        final (next, san) = pos.makeSan(move);
        final node = MoveNode._(
          parent: dst,
          position: next,
          move: move,
          san: san,
          comments: List.of(child.data.comments ?? const []),
          startingComments: List.of(child.data.startingComments ?? const []),
          nags: List.of(child.data.nags ?? const []),
        );
        dst.children.add(node);
        walk(child, node);
      }
    }

    walk(game.moves, tree.root);
    return tree;
  }

  PgnGame<PgnNodeData> toPgnGame(Map<String, String> headers) {
    final root = PgnNode<PgnNodeData>();
    void walk(MoveNode src, PgnNode<PgnNodeData> dst) {
      for (final child in src.children) {
        final node = PgnChildNode<PgnNodeData>(
          PgnNodeData(
            san: child.san,
            comments: child.comments.isEmpty ? null : List.of(child.comments),
            startingComments: child.startingComments.isEmpty ? null : List.of(child.startingComments),
            nags: child.nags.isEmpty ? null : List.of(child.nags),
          ),
        );
        dst.children.add(node);
        walk(child, node);
      }
    }

    walk(this.root, root);
    return PgnGame(headers: headers, moves: root, comments: List.of(gameComments));
  }

  /// Só os lances (sem cabeçalhos), para guardar no banco.
  String toMovetext() {
    final pgn = toPgnGame({}).makePgn().trim();
    return pgn;
  }

  MoveNode nodeAt(List<int> path) {
    var node = root;
    for (final i in path) {
      if (i < 0 || i >= node.children.length) break;
      node = node.children[i];
    }
    return node;
  }

  static List<int> parsePath(String s) =>
      s.split(',').where((e) => e.isNotEmpty).map(int.tryParse).whereType<int>().toList();

  static String formatPath(List<int> path) => path.join(',');

  /// Joga [move] a partir de [at]. Reaproveita o nó se o lance já existe.
  MoveNode play(MoveNode at, Move move, {bool draft = false}) {
    for (final c in at.children) {
      if (c.uci == move.uci) return c;
    }
    final (next, san) = at.position.makeSan(move);
    final node = MoveNode._(parent: at, position: next, move: move, san: san, draft: draft);
    at.children.add(node);
    return node;
  }

  /// Remove o nó e tudo o que vem depois dele.
  MoveNode delete(MoveNode node) {
    final parent = node.parent;
    if (parent == null) return node;
    parent.children.remove(node);
    return parent;
  }

  /// Torna a linha deste nó a principal, desde a raiz.
  void promoteToMainline(MoveNode node) {
    MoveNode n = node;
    while (n.parent != null) {
      final siblings = n.parent!.children;
      siblings.remove(n);
      siblings.insert(0, n);
      n = n.parent!;
    }
  }

  /// Sobe a variante um nível (troca com o irmão anterior).
  void promoteVariation(MoveNode node) {
    MoveNode n = node;
    while (n.parent != null && n.isMainContinuation) {
      n = n.parent!;
    }
    final parent = n.parent;
    if (parent == null) return;
    final i = parent.children.indexOf(n);
    if (i <= 0) return;
    parent.children
      ..removeAt(i)
      ..insert(i - 1, n);
  }

  bool get hasDraft {
    bool walk(MoveNode n) => n.draft || n.children.any(walk);
    return walk(root);
  }

  void clearDraft() {
    void walk(MoveNode n) {
      n.draft = false;
      n.children.forEach(walk);
    }

    walk(root);
  }

  /// Marca como rascunho os lances que não existem em [saved] (usado ao
  /// restaurar uma análise não salva).
  void markDraftAgainst(MoveTree saved) {
    void walk(MoveNode mine, MoveNode? theirs) {
      for (final c in mine.children) {
        MoveNode? match;
        if (theirs != null) {
          for (final t in theirs.children) {
            if (t.uci == c.uci) {
              match = t;
              break;
            }
          }
        }
        if (match == null) {
          c.draft = true;
        }
        walk(c, match);
      }
    }

    walk(root, saved.root);
  }

  List<MoveNode> get mainline {
    final out = <MoveNode>[];
    var n = root;
    while (n.children.isNotEmpty) {
      n = n.children.first;
      out.add(n);
    }
    return out;
  }
}
