import 'package:dartchess/dartchess.dart';

import '../db/models.dart';
import 'move_tree.dart';
import 'openings.dart';

/// Nome do cabeçalho PGN usado no backup para lembrar a pasta da partida.
const kFolderHeader = 'BookcaseFolder';

const _knownHeaders = {
  // 'Rated' fica nos cabeçalhos extras (valendo rating no Chess.com)
  'Event', 'Site', 'Date', 'Round', 'White', 'Black', 'Result', 'WhiteElo', 'BlackElo',
  'TimeControl', 'Termination', 'ECO', 'Opening', 'FEN', 'SetUp', 'Annotator', 'PlyCount',
  'BookcaseSide', 'BookcaseSpeed', 'BookcaseTags', 'BookcaseNotes', kFolderHeader,
  'BookcaseSourceId', 'BookcaseUid',
};

/// Rótulos dos motivos de resultado (como no Chess.com/Lichess).
const terminationOptions = <String>[
  'Xeque-mate',
  'Abandono',
  'Tempo',
  'Acordo',
  'Afogamento',
  'Repetição',
  'Material insuficiente',
  '50 lances',
  'W.O.',
];

const speedOptions = <String>['Clássico', 'Rápido', 'Blitz', 'Bullet', 'Correspondência'];

String _pgnDate(String d) => d.isEmpty ? '????.??.??' : d;

/// Data PGN (AAAA.MM.DD) para exibição (DD/MM/AAAA).
String displayDate(String pgnDate) {
  final m = RegExp(r'^(\d{4})\.(\d{2}|\?\?)\.(\d{2}|\?\?)$').firstMatch(pgnDate);
  if (m == null) return pgnDate;
  final y = m.group(1)!, mo = m.group(2)!, d = m.group(3)!;
  if (mo == '??') return y;
  if (d == '??') return '$mo/$y';
  return '$d/$mo/$y';
}

String pgnDateFrom(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';

DateTime? parsePgnDate(String s) {
  final m = RegExp(r'^(\d{4})\.(\d{2})\.(\d{2})$').firstMatch(s);
  if (m == null) return null;
  return DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
}

String displayResult(String r) => switch (r) {
      '1/2-1/2' => '½-½',
      '' => '*',
      _ => r,
    };

/// Estima o ritmo como o Lichess: tempo base + 40 × incremento.
/// Primeiro período de um controle como "40/5400+30:1800+30" ou "40/7200:3600":
/// (segundos, incremento). "1/259200" (um lance a cada 3 dias) é correspondência: null.
(int, int)? _periodTc(String tc) {
  final m = RegExp(r'^(\d+)/(\d+)(?:\+(\d+))?$').firstMatch(tc.split(':').first.trim());
  if (m == null) return null;
  final secs = int.parse(m.group(2)!);
  if (secs >= 86400) return null;
  return (secs, int.tryParse(m.group(3) ?? '') ?? 0);
}

String speedFor(int baseSeconds, int incSeconds) {
  final est = baseSeconds + 40 * incSeconds;
  if (est < 180) return 'Bullet';
  if (est < 480) return 'Blitz';
  if (est < 1500) return 'Rápido';
  return 'Clássico';
}

String _englishTermination(String t) => switch (t) {
      'Xeque-mate' => 'Checkmate',
      'Abandono' => 'Resignation',
      'Tempo' => 'Time forfeit',
      'Acordo' => 'Agreement',
      'Afogamento' => 'Stalemate',
      'Repetição' => 'Repetition',
      'Material insuficiente' => 'Insufficient material',
      '50 lances' => '50-move rule',
      'W.O.' => 'Abandoned',
      _ => t,
    };

String _portugueseTermination(String t) {
  final l = t.toLowerCase();
  if (l.contains('checkmate') || l.contains('mate')) return 'Xeque-mate';
  if (l.contains('resign')) return 'Abandono';
  if (l.contains('time')) return 'Tempo';
  if (l.contains('agree')) return 'Acordo';
  if (l.contains('stalemate')) return 'Afogamento';
  if (l.contains('repetition')) return 'Repetição';
  if (l.contains('insufficient')) return 'Material insuficiente';
  if (l.contains('50')) return '50 lances';
  if (l.contains('abandon')) return 'W.O.';
  if (l == 'normal') return '';
  return t;
}

/// Cabeçalhos PGN da partida, a partir dos campos salvos.
Map<String, String> headersFor(GameRecord g, {String? folderPath}) {
  final h = <String, String>{
    'Event': g.event.isEmpty ? '?' : g.event,
    'Site': g.site.isEmpty ? '?' : g.site,
    'Date': _pgnDate(g.date),
    'Round': g.round.isEmpty ? '?' : g.round,
    'White': g.white.isEmpty ? '?' : g.white,
    'Black': g.black.isEmpty ? '?' : g.black,
    'Result': g.result.isEmpty ? '*' : g.result,
  };
  if (g.whiteElo.isNotEmpty) h['WhiteElo'] = g.whiteElo;
  if (g.blackElo.isNotEmpty) h['BlackElo'] = g.blackElo;
  final base = int.tryParse(g.timeInitial);
  final inc = int.tryParse(g.timeIncrement) ?? 0;
  if (base != null) h['TimeControl'] = '${base * 60}+$inc';
  if (g.termination.isNotEmpty) h['Termination'] = _englishTermination(g.termination);
  if (g.eco.isNotEmpty) h['ECO'] = g.eco;
  if (g.opening.isNotEmpty) h['Opening'] = g.opening;
  if (g.startFen.isNotEmpty) {
    h['SetUp'] = '1';
    h['FEN'] = g.startFen;
  }
  if (g.mySide.isNotEmpty) h['BookcaseSide'] = g.mySide;
  if (g.speed.isNotEmpty) h['BookcaseSpeed'] = g.speed;
  if (g.tags.isNotEmpty) h['BookcaseTags'] = g.tags;
  if (g.notes.isNotEmpty) h['BookcaseNotes'] = g.notes.replaceAll('\n', ' / ');
  if (folderPath != null && folderPath.isNotEmpty) h[kFolderHeader] = folderPath;
  // identificadores: reimportar um backup não duplica nada
  g.ensureIds();
  h['BookcaseSourceId'] = g.sourceId;
  h['BookcaseUid'] = g.uid;
  for (final line in g.extraHeaders.split('\n')) {
    final i = line.indexOf('\t');
    if (i > 0) h.putIfAbsent(line.substring(0, i), () => line.substring(i + 1));
  }
  return h;
}

/// PGN completo, pronto para exportar.
String exportPgn(GameRecord g, {String? folderPath}) {
  final tree = MoveTree.fromPgn(g.movetext, fen: g.startFen);
  return tree.toPgnGame(headersFor(g, folderPath: folderPath)).makePgn();
}

/// Cria um registro de partida a partir de um PGN importado.
GameRecord recordFromPgn(PgnGame<PgnNodeData> game, {int? folderId, List<String> myNames = const []}) {
  final h = game.headers;
  String v(String k) {
    final s = (h[k] ?? '').trim();
    return (s == '?' || s == '????.??.??') ? '' : s;
  }

  final fen = v('FEN');
  final rec = GameRecord(folderId: folderId, startFen: fen);
  rec.white = v('White');
  rec.black = v('Black');
  rec.whiteElo = v('WhiteElo');
  rec.blackElo = v('BlackElo');
  rec.result = h['Result'] ?? '*';
  rec.event = v('Event');
  rec.site = v('Site');
  rec.date = v('Date');
  rec.round = v('Round');
  rec.eco = v('ECO');
  rec.opening = v('Opening');
  rec.termination = _portugueseTermination(v('Termination'));
  rec.mySide = v('BookcaseSide');
  rec.tags = v('BookcaseTags');
  rec.notes = v('BookcaseNotes');
  rec.sourceId = v('BookcaseSourceId');
  rec.uid = v('BookcaseUid');

  final tcRaw = v('TimeControl');
  final tc = RegExp(r'^(\d+)\s*\+\s*(\d+)$').firstMatch(tcRaw);
  if (tc != null) {
    // "5400+30" é o padrão PGN (segundos); "90 + 30" (com espaços) foi digitado em minutos.
    final inMinutes = tcRaw.contains(' ');
    final base = int.parse(tc.group(1)!) * (inMinutes ? 60 : 1);
    final inc = int.parse(tc.group(2)!);
    rec.timeInitial = (base ~/ 60).toString();
    rec.timeIncrement = inc.toString();
    rec.speed = speedFor(base, inc);
  } else if (RegExp(r'^\d+$').hasMatch(tcRaw)) {
    final base = int.parse(tcRaw);
    rec.timeInitial = (base ~/ 60).toString();
    rec.timeIncrement = '0';
    rec.speed = speedFor(base, 0);
  } else if (_periodTc(tcRaw) case (final base, final inc)) {
    // vários períodos ("40/5400+30:1800+30", clássico FIDE): vale o primeiro
    rec.timeInitial = (base ~/ 60).toString();
    rec.timeIncrement = inc.toString();
    rec.speed = speedFor(base, inc);
  } else if (tcRaw == '-' || tcRaw.contains('/')) {
    rec.speed = 'Correspondência';
  }
  if (v('BookcaseSpeed').isNotEmpty) rec.speed = v('BookcaseSpeed');
  if (rec.mySide.isEmpty && myNames.isNotEmpty) {
    bool isMe(String player) {
      final p = _norm(player);
      return p.isNotEmpty && myNames.map(_norm).any((n) => n == p);
    }

    if (isMe(rec.white)) {
      rec.mySide = 'white';
    } else if (isMe(rec.black)) {
      rec.mySide = 'black';
    }
  }

  final extras = <String>[];
  h.forEach((k, val) {
    if (!_knownHeaders.contains(k) && val.trim().isNotEmpty) extras.add('$k\t$val');
  });
  rec.extraHeaders = extras.join('\n');

  // Converte a árvore para garantir lances válidos e numeração correta.
  final tree = MoveTree.fromPgn(game.makePgn(), fen: fen);
  rec.movetext = tree.toMovetext();
  rec.plyCount = tree.mainline.length;
  rec.ensureIds();
  if (rec.eco.isEmpty || rec.opening.isEmpty) {
    final op = Openings.instance.lookup(tree.mainline);
    if (op != null) {
      if (rec.eco.isEmpty) rec.eco = op.eco;
      if (rec.opening.isEmpty) rec.opening = op.name;
    }
  }
  return rec;
}

List<PgnGame<PgnNodeData>> parseManyPgn(String text) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (normalized.isEmpty) return const [];
  final games = PgnGame.parseMultiGamePgn(normalized);
  return games.where((g) => g.moves.children.isNotEmpty || g.headers['FEN'] != null || g.headers.length > 7).toList();
}

/// Resultado do jogo pela posição final, se houver.
String? resultFromPosition(Position pos) {
  final o = pos.outcome;
  if (o == null) return null;
  if (o.winner == Side.white) return '1-0';
  if (o.winner == Side.black) return '0-1';
  return '1/2-1/2';
}

String _norm(String s) => s.toLowerCase().trim();

/// Nomes separados por vírgula (ex.: "Ana Souza, anasouza").
List<String> splitNames(String s) => s.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
