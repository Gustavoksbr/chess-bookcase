import 'dart:math';

/// Pasta da biblioteca. Pode conter subpastas e partidas.
class Folder {
  Folder({
    this.id,
    this.parentId,
    required this.name,
    this.event = '',
    this.site = '',
    this.dateStart = '',
    this.dateEnd = '',
    this.timeControl = '',
    this.notes = '',
    this.color = 0,
    this.kind = '',
    this.meta = '',
    int? createdAt,
    int? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
        updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  int? id;
  int? parentId;

  /// '' = pasta comum; 'opponent' = pasta de preparação contra um oponente.
  String kind;

  /// Dados extras (JSON). Para oponentes: usuários no Chess.com e no Lichess.
  String meta;

  bool get isOpponent => kind == 'opponent';
  String name;
  String event;
  String site;

  /// Datas no formato PGN (AAAA.MM.DD).
  String dateStart;
  String dateEnd;

  /// Ritmo livre, ex.: "90 min + 30 s".
  String timeControl;
  String notes;
  int color;
  int createdAt;
  int updatedAt;

  Map<String, Object?> toMap() => {
        'id': id,
        'parent_id': parentId,
        'name': name,
        'event': event,
        'site': site,
        'date_start': dateStart,
        'date_end': dateEnd,
        'time_control': timeControl,
        'notes': notes,
        'color': color,
        'kind': kind,
        'meta': meta,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory Folder.fromMap(Map<String, Object?> m) => Folder(
        id: m['id'] as int?,
        parentId: m['parent_id'] as int?,
        name: (m['name'] as String?) ?? '',
        event: (m['event'] as String?) ?? '',
        site: (m['site'] as String?) ?? '',
        dateStart: (m['date_start'] as String?) ?? '',
        dateEnd: (m['date_end'] as String?) ?? '',
        timeControl: (m['time_control'] as String?) ?? '',
        notes: (m['notes'] as String?) ?? '',
        color: (m['color'] as int?) ?? 0,
        kind: (m['kind'] as String?) ?? '',
        meta: (m['meta'] as String?) ?? '',
        createdAt: m['created_at'] as int?,
        updatedAt: m['updated_at'] as int?,
      );
}

/// Resumo de uma pasta para listagem.
class FolderSummary {
  FolderSummary(this.folder, this.subfolderCount, this.gameCount, [this.lastActivity = 0, this.lastOpened = 0]);
  final Folder folder;
  final int subfolderCount;
  final int gameCount;

  /// Última mudança na pasta ou em qualquer partida dela (subpastas incluídas).
  final int lastActivity;

  /// Última vez que uma partida dela foi aberta.
  final int lastOpened;
}

/// Ordens das pastas: 'activity' (atualizadas por último), 'name', 'opened', 'size', 'created'.
void sortFolders(List<FolderSummary> list, String mode) {
  int byName(FolderSummary a, FolderSummary b) => a.folder.name.toLowerCase().compareTo(b.folder.name.toLowerCase());
  list.sort((a, b) {
    final c = switch (mode) {
      'name' => 0,
      'opened' => b.lastOpened.compareTo(a.lastOpened),
      'size' => b.gameCount.compareTo(a.gameCount),
      'created' => b.folder.createdAt.compareTo(a.folder.createdAt),
      _ => b.lastActivity.compareTo(a.lastActivity),
    };
    return c != 0 ? c : byName(a, b);
  });
}

const folderSortLabels = {
  'activity': 'Atualizadas por último',
  'name': 'Ordem alfabética',
  'opened': 'Abertas por último',
  'size': 'Mais partidas',
  'created': 'Criadas por último',
};

/// Partida salva. Os lances (com variantes e comentários) ficam em [movetext]
/// no formato PGN; os metadados ficam em colunas próprias.
class GameRecord {
  GameRecord({
    this.id,
    this.folderId,
    this.movetext = '',
    this.startFen = '',
    this.white = '',
    this.black = '',
    this.whiteElo = '',
    this.blackElo = '',
    this.mySide = '',
    this.result = '*',
    this.termination = '',
    this.speed = '',
    this.timeInitial = '',
    this.timeIncrement = '',
    this.event = '',
    this.site = '',
    this.date = '',
    this.round = '',
    this.eco = '',
    this.opening = '',
    this.tags = '',
    this.notes = '',
    this.plyCount = 0,
    this.lastPath = '',
    this.extraHeaders = '',
    this.sourceId = '',
    this.uid = '',
    int? createdAt,
    int? updatedAt,
    this.openedAt = 0,
  })  : createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
        updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  int? id;
  int? folderId;
  String movetext;
  String startFen;
  String white;
  String black;
  String whiteElo;
  String blackElo;

  /// 'white', 'black' ou '' (não joguei).
  String mySide;
  String result;
  String termination;
  String speed;
  String timeInitial;
  String timeIncrement;
  String event;
  String site;

  /// Data no formato PGN (AAAA.MM.DD).
  String date;
  String round;
  String eco;
  String opening;

  /// Etiquetas separadas por vírgula.
  String tags;
  String notes;
  int plyCount;

  /// Caminho do último lance aberto (índices separados por vírgula).
  String lastPath;

  /// Outros cabeçalhos PGN importados, em linhas "Chave\tValor".
  String extraHeaders;

  /// Identificador da origem (ex.: "lichess:abcd1234", "chesscom:123") ou uma
  /// impressão digital da partida; evita importar a mesma partida duas vezes.
  String sourceId;

  /// Identificador interno único (para backup/sincronização).
  String uid;

  String? header(String name) {
    for (final line in extraHeaders.split('\n')) {
      if (line.startsWith('$name\t')) return line.substring(name.length + 1).trim();
    }
    return null;
  }

  /// Calcula [sourceId] e [uid] se ainda estiverem vazios.
  void ensureIds() {
    if (sourceId.isEmpty) sourceId = computeSourceId();
    if (uid.isEmpty) uid = _randomUid();
  }

  String computeSourceId() {
    final own = header('BookcaseSourceId');
    if (own != null && own.isNotEmpty) return own;
    final gameId = header('GameId');
    if (gameId != null && gameId.isNotEmpty) return 'lichess:$gameId';
    final lichess = RegExp(r'lichess\.org/([A-Za-z0-9]{8})').firstMatch(site);
    if (lichess != null) return 'lichess:${lichess.group(1)}';
    final chapter = RegExp(r'lichess\.org/study/\w+/(\w+)').firstMatch(header('ChapterURL') ?? '');
    if (chapter != null) return 'lichess-study:${chapter.group(1)}';
    final link = header('Link') ?? '';
    final cc = RegExp(r'chess\.com/(?:game/)?(live|daily)/(?:game/)?(\d+)').firstMatch(link);
    if (cc != null) return 'chesscom:${cc.group(2)}';
    if (link.isNotEmpty) return link;
    // sem identificador: impressão digital (jogadores, data, rodada e lances)
    final moves = movetext.replaceAll(RegExp(r'\{[^}]*\}'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    return 'fp:${_fnv('$white|$black|$date|$round|$startFen|$moves')}';
  }

  static String _fnv(String s) {
    var h = 0xcbf29ce484222325;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return h.toUnsigned(64).toRadixString(16);
  }

  static final _rnd = Random.secure();
  static String _randomUid() =>
      List.generate(16, (_) => _rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  int createdAt;
  int updatedAt;
  int openedAt;

  List<String> get tagList =>
      tags.split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toList();

  String get whiteLabel => white.isEmpty ? 'Brancas' : white;
  String get blackLabel => black.isEmpty ? 'Pretas' : black;

  String get title => '$whiteLabel × $blackLabel';

  /// Resultado do ponto de vista de quem usa o app: 1 vitória, 0.5 empate,
  /// 0 derrota, null se não jogou ou sem resultado.
  double? get myScore {
    if (mySide.isEmpty) return null;
    switch (result) {
      case '1-0':
        return mySide == 'white' ? 1 : 0;
      case '0-1':
        return mySide == 'black' ? 1 : 0;
      case '1/2-1/2':
        return 0.5;
    }
    return null;
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'folder_id': folderId,
        'movetext': movetext,
        'start_fen': startFen,
        'white': white,
        'black': black,
        'white_elo': whiteElo,
        'black_elo': blackElo,
        'my_side': mySide,
        'result': result,
        'termination': termination,
        'speed': speed,
        'time_initial': timeInitial,
        'time_increment': timeIncrement,
        'event': event,
        'site': site,
        'date': date,
        'round': round,
        'eco': eco,
        'opening': opening,
        'tags': tags,
        'notes': notes,
        'ply_count': plyCount,
        'last_path': lastPath,
        'extra_headers': extraHeaders,
        'source_id': sourceId,
        'uid': uid,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'opened_at': openedAt,
      };

  factory GameRecord.fromMap(Map<String, Object?> m) {
    String s(String k) => (m[k] as String?) ?? '';
    return GameRecord(
      id: m['id'] as int?,
      folderId: m['folder_id'] as int?,
      movetext: s('movetext'),
      startFen: s('start_fen'),
      white: s('white'),
      black: s('black'),
      whiteElo: s('white_elo'),
      blackElo: s('black_elo'),
      mySide: s('my_side'),
      result: m['result'] as String? ?? '*',
      termination: s('termination'),
      speed: s('speed'),
      timeInitial: s('time_initial'),
      timeIncrement: s('time_increment'),
      event: s('event'),
      site: s('site'),
      date: s('date'),
      round: s('round'),
      eco: s('eco'),
      opening: s('opening'),
      tags: s('tags'),
      notes: s('notes'),
      plyCount: (m['ply_count'] as int?) ?? 0,
      lastPath: s('last_path'),
      extraHeaders: s('extra_headers'),
      sourceId: s('source_id'),
      uid: s('uid'),
      createdAt: m['created_at'] as int?,
      updatedAt: m['updated_at'] as int?,
      openedAt: (m['opened_at'] as int?) ?? 0,
    );
  }

  GameRecord copy() => GameRecord.fromMap(toMap());
}

/// Um tabuleiro aberto na aba Tabuleiro: uma partida salva ou um rascunho.
class OpenBoard {
  OpenBoard({
    this.id,
    this.gameId,
    this.movetext = '',
    this.startFen = '',
    this.path = '',
    this.mode = 'analysis',
    this.siblingIds = const [],
    int? openedAt,
  }) : openedAt = openedAt ?? DateTime.now().millisecondsSinceEpoch;

  int? id;

  /// Partida salva (nulo = rascunho que não está na biblioteca).
  int? gameId;

  /// Lances do rascunho; numa partida salva, a análise ainda não salva (ou vazio).
  String movetext;
  String startFen;
  String path;

  /// 'edit' ou 'analysis'.
  String mode;
  List<int> siblingIds;
  int openedAt;

  bool get isDraft => gameId == null;

  Map<String, Object?> toMap() => {
        'id': id,
        'game_id': gameId,
        'movetext': movetext,
        'start_fen': startFen,
        'path': path,
        'mode': mode,
        'sibling_ids': siblingIds.join(','),
        'opened_at': openedAt,
      };

  factory OpenBoard.fromMap(Map<String, Object?> m) => OpenBoard(
        id: m['id'] as int?,
        gameId: m['game_id'] as int?,
        movetext: (m['movetext'] as String?) ?? '',
        startFen: (m['start_fen'] as String?) ?? '',
        path: (m['path'] as String?) ?? '',
        mode: (m['mode'] as String?) ?? 'analysis',
        siblingIds: ((m['sibling_ids'] as String?) ?? '')
            .split(',')
            .map(int.tryParse)
            .whereType<int>()
            .toList(),
        openedAt: m['opened_at'] as int?,
      );
}
