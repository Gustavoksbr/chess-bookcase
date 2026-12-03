import 'package:flutter/services.dart' show rootBundle;

import 'move_tree.dart';

class Opening {
  const Opening(this.eco, this.name);
  final String eco;
  final String name;
}

/// Nomes de aberturas (base aberta do Lichess, lichess-org/chess-openings).
class Openings {
  Openings._();
  static final Openings instance = Openings._();

  final Map<String, Opening> _byEpd = {};

  /// Texto original da tabela (para carregar de novo em outro isolate).
  String raw = '';

  Future<void> load() async {
    if (_byEpd.isNotEmpty) return;
    try {
      loadFromText(await rootBundle.loadString('assets/openings.tsv'));
    } catch (_) {
      // Sem nomes de abertura: o app continua funcionando.
    }
  }

  void loadFromText(String text) {
    if (_byEpd.isNotEmpty || text.isEmpty) return;
    raw = text;
    for (final line in text.split('\n')) {
      final parts = line.split('\t');
      if (parts.length < 3) continue;
      _byEpd[parts[0]] = Opening(parts[1], parts[2]);
    }
  }

  static String _key(String fen) => fen.split(' ').take(2).join(' ');

  Opening? forFen(String fen) => _byEpd[_key(fen)];

  /// A abertura mais específica encontrada ao longo da linha.
  Opening? lookup(List<MoveNode> line) {
    Opening? found;
    for (final n in line.take(40)) {
      final o = forFen(n.position.fen);
      if (o != null) found = o;
    }
    return found;
  }
}
