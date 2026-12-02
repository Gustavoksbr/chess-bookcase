import 'dart:convert';

import '../chess/pgn_io.dart';
import '../db/models.dart';

/// Filtro da preparação, salvo em cada pasta (como no OpeningTree).
class PrepFilter {
  PrepFilter({
    Set<String>? speeds,
    this.from = '',
    this.to = '',
    this.rated = '',
    this.minOppElo,
    this.maxOppElo,
    this.color = '',
  }) : speeds = speeds ?? {};

  /// Ritmos aceitos (vazio = todos). Valores de [speedOptions].
  Set<String> speeds;

  /// Período, em datas PGN (AAAA.MM.DD). Vazio = sem limite.
  String from;
  String to;

  /// '' = tanto faz, 'yes' = só valendo rating, 'no' = só sem rating.
  String rated;

  /// Rating do adversário de quem está sendo estudado.
  int? minOppElo;
  int? maxOppElo;

  /// Cor jogada pelo dono das partidas: '', 'white' ou 'black'.
  String color;

  bool get isEmpty =>
      speeds.isEmpty && from.isEmpty && to.isEmpty && rated.isEmpty && minOppElo == null && maxOppElo == null;

  /// Filtro sem a cor (a cor não muda o que é baixado).
  String get downloadSignature => jsonEncode((toJson()..remove('color')));

  Map<String, dynamic> toJson() => {
        'speeds': speeds.toList()..sort(),
        'from': from,
        'to': to,
        'rated': rated,
        'minOppElo': minOppElo,
        'maxOppElo': maxOppElo,
        'color': color,
      };

  factory PrepFilter.fromJson(Object? j) {
    if (j is! Map) return PrepFilter();
    return PrepFilter(
      speeds: ((j['speeds'] as List?) ?? const []).map((e) => '$e').toSet(),
      from: '${j['from'] ?? ''}',
      to: '${j['to'] ?? ''}',
      rated: '${j['rated'] ?? ''}',
      minOppElo: j['minOppElo'] as int?,
      maxOppElo: j['maxOppElo'] as int?,
      color: '${j['color'] ?? ''}',
    );
  }

  PrepFilter copy() => PrepFilter.fromJson(jsonDecode(jsonEncode(toJson())));

  /// Resumo curto para mostrar na pasta.
  String summary({bool withColor = false}) {
    final parts = <String>[
      if (withColor && color == 'white') 'só de brancas',
      if (withColor && color == 'black') 'só de pretas',
      if (speeds.isNotEmpty) speeds.join(', '),
      if (from.isNotEmpty && to.isNotEmpty)
        '${displayDate(from)} a ${displayDate(to)}'
      else if (from.isNotEmpty)
        'desde ${displayDate(from)}'
      else if (to.isNotEmpty)
        'até ${displayDate(to)}',
      if (rated == 'yes') 'valendo rating',
      if (rated == 'no') 'sem rating',
      if (minOppElo != null || maxOppElo != null) 'adversário ${minOppElo ?? 0}–${maxOppElo ?? '∞'}',
    ];
    return parts.isEmpty ? (withColor ? 'Tudo' : 'Sem filtro') : parts.join(' · ');
  }

  /// A partida passa no filtro? [color] é a cor do dono das partidas nela.
  bool matches(GameRecord g, String gameColor) {
    if (color.isNotEmpty && gameColor != color) return false;
    if (speeds.isNotEmpty && !speeds.contains(g.speed)) return false;
    if (from.isNotEmpty && (g.date.isEmpty || g.date.compareTo(from) < 0)) return false;
    if (to.isNotEmpty && (g.date.isEmpty || g.date.compareTo(to) > 0)) return false;
    if (rated.isNotEmpty) {
      final r = isRated(g);
      if (r == null || (rated == 'yes') != r) return false;
    }
    if (minOppElo != null || maxOppElo != null) {
      final elo = int.tryParse(gameColor == 'white'
          ? g.blackElo
          : gameColor == 'black'
              ? g.whiteElo
              : '');
      if (elo == null) return false;
      if (minOppElo != null && elo < minOppElo!) return false;
      if (maxOppElo != null && elo > maxOppElo!) return false;
    }
    return true;
  }
}

/// Partida valendo rating? null = desconhecido.
bool? isRated(GameRecord g) {
  for (final line in g.extraHeaders.split('\n')) {
    if (line.startsWith('Rated\t')) return line.substring(6).trim() == 'true';
  }
  final e = g.event.toLowerCase();
  if (e.contains('casual')) return false;
  if (e.contains('rated')) return true;
  return null;
}

// ------------------------------------------------------------- dados da pasta

Map<String, dynamic> folderMeta(Folder f) {
  try {
    final m = jsonDecode(f.meta);
    if (m is Map<String, dynamic>) return m;
  } catch (_) {}
  return {};
}

void setFolderMeta(Folder f, Map<String, dynamic> m) => f.meta = jsonEncode(m);

PrepFilter folderFilter(Folder f) => PrepFilter.fromJson(folderMeta(f)['filter']);

void setFolderFilter(Folder f, PrepFilter filter) {
  final m = folderMeta(f);
  m['filter'] = filter.toJson();
  setFolderMeta(f, m);
}

/// Filtro de download de um site ('chesscom' ou 'lichess') numa pasta de oponente.
PrepFilter siteFilter(Folder f, String site) {
  final m = folderMeta(f);
  final own = m['filter_$site'];
  if (own != null) return PrepFilter.fromJson(own);
  return PrepFilter.fromJson(m['filter'])..color = ''; // pastas antigas: um filtro só
}

void setSiteFilter(Folder f, String site, PrepFilter filter) {
  final m = folderMeta(f);
  m['filter_$site'] = filter.toJson();
  setFolderMeta(f, m);
}

String colorLabel(String color) => switch (color) {
      'white' => 'só de brancas',
      'black' => 'só de pretas',
      _ => '',
    };
