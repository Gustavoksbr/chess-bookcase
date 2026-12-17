import 'dart:math' as math;
import 'package:path/path.dart' as p;
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:sqflite/sqflite.dart';

import '../settings.dart';
import 'models.dart';

/// Acesso ao banco local (SQLite). Tudo fica salvo apenas no celular.
class LibraryDb {
  LibraryDb._();
  static final LibraryDb instance = LibraryDb._();

  Database? _db;

  /// Muda a cada gravação na biblioteca: as telas abertas escutam e se atualizam
  /// sozinhas (ex.: apagar uma partida não deixa "fantasmas" na lista).
  final changes = ValueNotifier<int>(0);
  void _touch() => changes.value++;

  Future<Database> get db async => _db ??= await _open();

  Future<Database> _open() async {
    final dir = await getDatabasesPath();
    return openDatabase(
      p.join(dir, 'chess_bookcase.db'),
      version: 6,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        // o app e o serviço de download podem usar o banco ao mesmo tempo: espera em vez de falhar
        await db.rawQuery('PRAGMA busy_timeout = 5000');
      },
      onUpgrade: (db, from, to) async {
        if (from < 2) await _createBoards(db);
        if (from < 3) {
          await db.execute("ALTER TABLE folders ADD COLUMN kind TEXT NOT NULL DEFAULT ''");
          await db.execute("ALTER TABLE folders ADD COLUMN meta TEXT NOT NULL DEFAULT ''");
        }
        if (from < 4) {
          await db.execute("ALTER TABLE games ADD COLUMN source_id TEXT NOT NULL DEFAULT ''");
          await db.execute("ALTER TABLE games ADD COLUMN uid TEXT NOT NULL DEFAULT ''");
          await db.execute('CREATE INDEX IF NOT EXISTS games_source ON games(source_id)');
        }
        if (from < 5) await _createPositions(db, alterGames: true);
        if (from < 6) {
          // a fonte "Presencial (FIDE 123)" passou a se chamar "FIDE (123)"
          await db.execute("UPDATE folders SET name = 'FIDE (' || substr(name, 18) "
              "WHERE kind = 'source' AND name LIKE 'Presencial (FIDE %'");
        }
      },
      onCreate: (db, version) async {
        await _createBoards(db);
        await db.execute('''
          CREATE TABLE folders (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            parent_id INTEGER REFERENCES folders(id) ON DELETE CASCADE,
            name TEXT NOT NULL,
            event TEXT NOT NULL DEFAULT '',
            site TEXT NOT NULL DEFAULT '',
            date_start TEXT NOT NULL DEFAULT '',
            date_end TEXT NOT NULL DEFAULT '',
            time_control TEXT NOT NULL DEFAULT '',
            notes TEXT NOT NULL DEFAULT '',
            color INTEGER NOT NULL DEFAULT 0,
            kind TEXT NOT NULL DEFAULT '',
            meta TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )''');
        await db.execute('''
          CREATE TABLE games (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            folder_id INTEGER REFERENCES folders(id) ON DELETE CASCADE,
            movetext TEXT NOT NULL DEFAULT '',
            start_fen TEXT NOT NULL DEFAULT '',
            white TEXT NOT NULL DEFAULT '',
            black TEXT NOT NULL DEFAULT '',
            white_elo TEXT NOT NULL DEFAULT '',
            black_elo TEXT NOT NULL DEFAULT '',
            my_side TEXT NOT NULL DEFAULT '',
            result TEXT NOT NULL DEFAULT '*',
            termination TEXT NOT NULL DEFAULT '',
            speed TEXT NOT NULL DEFAULT '',
            time_initial TEXT NOT NULL DEFAULT '',
            time_increment TEXT NOT NULL DEFAULT '',
            event TEXT NOT NULL DEFAULT '',
            site TEXT NOT NULL DEFAULT '',
            date TEXT NOT NULL DEFAULT '',
            round TEXT NOT NULL DEFAULT '',
            eco TEXT NOT NULL DEFAULT '',
            opening TEXT NOT NULL DEFAULT '',
            tags TEXT NOT NULL DEFAULT '',
            notes TEXT NOT NULL DEFAULT '',
            ply_count INTEGER NOT NULL DEFAULT 0,
            last_path TEXT NOT NULL DEFAULT '',
            extra_headers TEXT NOT NULL DEFAULT '',
            source_id TEXT NOT NULL DEFAULT '',
            uid TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            opened_at INTEGER NOT NULL DEFAULT 0,
            pos_indexed INTEGER NOT NULL DEFAULT 0
          )''');
        await db.execute('CREATE INDEX games_folder ON games(folder_id)');
        await db.execute('CREATE INDEX games_source ON games(source_id)');
        await db.execute('CREATE INDEX folders_parent ON folders(parent_id)');
        await _createPositions(db, alterGames: false);
      },
    );
  }

  /// Índice de posições (como o explorador do Lichess): cada partida é processada uma
  /// vez e cada posição por que ela passou vira uma linha. A árvore consulta isso.
  static Future<void> _createPositions(Database db, {required bool alterGames}) async {
    if (alterGames) {
      await db.execute('ALTER TABLE games ADD COLUMN pos_indexed INTEGER NOT NULL DEFAULT 0');
    }
    await db.execute('''
      CREATE TABLE IF NOT EXISTS positions (
        game_id INTEGER NOT NULL REFERENCES games(id) ON DELETE CASCADE,
        ply INTEGER NOT NULL,
        pos INTEGER NOT NULL,
        san TEXT NOT NULL
      )''');
    await db.execute('CREATE INDEX IF NOT EXISTS positions_pos ON positions(pos)');
    await db.execute('CREATE INDEX IF NOT EXISTS positions_game ON positions(game_id)');
  }

  static Future<void> _createBoards(Database db) async {
    await db.execute('''
      CREATE TABLE boards (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        game_id INTEGER REFERENCES games(id) ON DELETE CASCADE,
        movetext TEXT NOT NULL DEFAULT '',
        start_fen TEXT NOT NULL DEFAULT '',
        path TEXT NOT NULL DEFAULT '',
        mode TEXT NOT NULL DEFAULT 'analysis',
        sibling_ids TEXT NOT NULL DEFAULT '',
        opened_at INTEGER NOT NULL
      )''');
  }

  // ------------------------------------------------------ tabuleiros abertos

  Future<List<OpenBoard>> openBoards() async {
    final rows = await (await db).query('boards', orderBy: 'opened_at DESC');
    return rows.map(OpenBoard.fromMap).toList();
  }

  Future<int> insertBoard(OpenBoard b) async {
    final map = b.toMap()..remove('id');
    final id = await (await db).insert('boards', map);
    b.id = id;
    return id;
  }

  Future<void> updateBoard(OpenBoard b) async {
    await (await db).update('boards', b.toMap(), where: 'id = ?', whereArgs: [b.id]);
  }

  Future<void> deleteBoard(int id) async {
    await (await db).delete('boards', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------------------------------------------------------- pastas

  Future<Folder?> folder(int id) async {
    final rows = await (await db).query('folders', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Folder.fromMap(rows.first);
  }

  Future<List<FolderSummary>> subfolders(int? parentId) async {
    final d = await db;
    final all = (await d.query('folders', columns: ['id', 'parent_id']))
        .map((r) => (r['id'] as int, r['parent_id'] as int?))
        .toList();
    final direct = {
      for (final r in await d.rawQuery('SELECT folder_id, COUNT(*) AS n FROM games GROUP BY folder_id'))
        r['folder_id'] as int?: r['n'] as int
    };
    // atividade: a pasta em si (renomear, atualizar uma fonte) e as partidas dela
    final act = <int, int>{};
    final opened = <int, int>{};
    for (final r in await d.rawQuery(
        'SELECT folder_id, MAX(MAX(updated_at, created_at)) AS a, MAX(opened_at) AS o FROM games WHERE folder_id IS NOT NULL GROUP BY folder_id')) {
      act[r['folder_id'] as int] = (r['a'] as int?) ?? 0;
      opened[r['folder_id'] as int] = (r['o'] as int?) ?? 0;
    }
    for (final r in await d.query('folders', columns: ['id', 'updated_at'])) {
      final id = r['id'] as int, u = (r['updated_at'] as int?) ?? 0;
      if (u > (act[id] ?? 0)) act[id] = u;
    }
    final children = <int?, List<int>>{};
    for (final (id, parent) in all) {
      children.putIfAbsent(parent, () => []).add(id);
    }
    // total de partidas da pasta somando as subpastas
    final total = <int, int>{};
    int count(int id) =>
        total[id] ??= (direct[id] ?? 0) + (children[id] ?? const <int>[]).fold(0, (s, c) => s + count(c));
    final rows = await d.query(
      'folders',
      where: parentId == null ? 'parent_id IS NULL' : 'parent_id = ?',
      whereArgs: parentId == null ? [] : [parentId],
      orderBy: 'name COLLATE NOCASE',
    );
    final actT = <int, int>{}, openT = <int, int>{};
    int deep(int id, Map<int, int> own, Map<int, int> memo) => memo[id] ??= (children[id] ?? const <int>[])
        .fold(own[id] ?? 0, (m, c) => math.max(m, deep(c, own, memo)));
    final list = rows.map((r) {
      final f = Folder.fromMap(r);
      return FolderSummary(f, children[f.id]?.length ?? 0, count(f.id!), deep(f.id!, act, actT), deep(f.id!, opened, openT));
    }).toList();
    // no serviço de download (outro processo) as configurações podem não estar carregadas
    sortFolders(list, AppSettings.instance.isLoaded ? AppSettings.instance.folderListSort : 'activity');
    return list;
  }

  Future<List<Folder>> allFolders() async {
    final rows = await (await db).query('folders', orderBy: 'name COLLATE NOCASE');
    return rows.map(Folder.fromMap).toList();
  }

  /// Caminho da raiz até a pasta (inclusive).
  Future<List<Folder>> folderPath(int? id) async {
    final path = <Folder>[];
    var current = id;
    var guard = 0;
    while (current != null && guard++ < 64) {
      final f = await folder(current);
      if (f == null) break;
      path.insert(0, f);
      current = f.parentId;
    }
    return path;
  }

  Future<int> insertFolder(Folder f) async {
    final map = f.toMap()..remove('id');
    final id = await (await db).insert('folders', map);
    f.id = id;
    _touch();
    return id;
  }

  Future<void> updateFolder(Folder f) async {
    f.updatedAt = DateTime.now().millisecondsSinceEpoch;
    await (await db).update('folders', f.toMap(), where: 'id = ?', whereArgs: [f.id]);
    _touch();
  }

  Future<void> deleteGamesIn(int folderId) async {
    await (await db).delete('games', where: 'folder_id = ?', whereArgs: [folderId]);
    _touch();
  }

  Future<void> deleteFolder(int id) async {
    await (await db).delete('folders', where: 'id = ?', whereArgs: [id]);
    _touch();
  }

  /// Encontra (ou cria) a subpasta com este nome.
  Future<int> ensureFolder(int? parentId, String name) async {
    final d = await db;
    final rows = await d.query(
      'folders',
      where: '${parentId == null ? 'parent_id IS NULL' : 'parent_id = ?'} AND name = ?',
      whereArgs: parentId == null ? [name] : [parentId, name],
    );
    if (rows.isNotEmpty) return rows.first['id'] as int;
    return insertFolder(Folder(parentId: parentId, name: name));
  }

  /// Verdadeiro se [candidate] é [folderId] ou está dentro dele.
  Future<bool> isInside(int candidate, int folderId) async {
    final path = await folderPath(candidate);
    return path.any((f) => f.id == folderId);
  }

  // -------------------------------------------------------------- partidas

  Future<GameRecord?> game(int id) async {
    final rows = await (await db).query('games', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : GameRecord.fromMap(rows.first);
  }

  /// Várias partidas numa consulta só, na ordem de [ids].
  Future<List<GameRecord>> gamesByIds(List<int> ids) async {
    final d = await db;
    final byId = <int, GameRecord>{};
    for (var i = 0; i < ids.length; i += 500) {
      final part = ids.sublist(i, math.min(i + 500, ids.length));
      final rows = await d.query('games', where: 'id IN (${List.filled(part.length, '?').join(',')})', whereArgs: part);
      for (final r in rows) {
        final g = GameRecord.fromMap(r);
        byId[g.id!] = g;
      }
    }
    return [for (final id in ids) if (byId[id] != null) byId[id]!];
  }

  /// Insere várias partidas numa transação (muito mais rápido que uma por uma).
  Future<void> insertGames(List<GameRecord> list) async {
    if (list.isEmpty) return;
    final d = await db;
    await d.transaction((txn) async {
      for (final g in list) {
        g.ensureIds();
        g.id = await txn.insert('games', g.toMap()..remove('id'));
      }
    });
    _touch();
  }

  Future<List<GameRecord>> games(int? folderId, {String sort = 'round'}) async {
    final rows = await (await db).query(
      'games',
      where: folderId == null ? 'folder_id IS NULL' : 'folder_id = ?',
      whereArgs: folderId == null ? [] : [folderId],
    );
    final list = rows.map(GameRecord.fromMap).toList();
    sortGames(list, sort);
    return list;
  }

  static void sortGames(List<GameRecord> list, String sort) {
    int roundKey(GameRecord g) {
      final m = RegExp(r'\d+').firstMatch(g.round);
      return m == null ? 1 << 30 : int.parse(m.group(0)!);
    }

    switch (sort) {
      case 'date':
        list.sort((a, b) {
          final c = b.date.compareTo(a.date);
          return c != 0 ? c : b.createdAt.compareTo(a.createdAt);
        });
      case 'added':
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case 'round':
      default:
        list.sort((a, b) {
          final c = roundKey(a).compareTo(roundKey(b));
          if (c != 0) return c;
          final d = a.date.compareTo(b.date);
          return d != 0 ? d : a.createdAt.compareTo(b.createdAt);
        });
    }
  }

  Future<List<GameRecord>> recentGames({int limit = 4}) async {
    final rows = await (await db).query(
      'games',
      where: 'opened_at > 0',
      orderBy: 'opened_at DESC',
      limit: limit,
    );
    return rows.map(GameRecord.fromMap).toList();
  }

  Future<List<GameRecord>> allGames() async {
    final rows = await (await db).query('games', orderBy: 'folder_id, id');
    return rows.map(GameRecord.fromMap).toList();
  }

  /// Todas as partidas da pasta e das subpastas.
  /// Colunas sem os lances (o mais pesado): para listas e árvores, que não precisam deles.
  static const _lightCols = 'g.id, g.folder_id, g.start_fen, g.white, g.black, g.white_elo, g.black_elo, '
      'g.my_side, g.result, g.termination, g.speed, g.time_initial, g.time_increment, g.event, g.site, '
      'g.date, g.round, g.eco, g.opening, g.tags, g.ply_count, g.extra_headers, g.source_id, g.uid, '
      'g.created_at, g.updated_at, g.opened_at';

  /// Partidas da pasta e das subpastas. [light]: sem os lances (bem mais rápido em pastas
  /// grandes; não use para exportar ou abrir a partida).
  Future<List<GameRecord>> gamesDeep(int folderId, {bool light = false}) async {
    final d = await db;
    final rows = await d.rawQuery('''
      WITH RECURSIVE tree(id) AS (
        SELECT ? UNION ALL SELECT f.id FROM folders f JOIN tree t ON f.parent_id = t.id
      )
      SELECT ${light ? _lightCols : 'g.*'} FROM games g WHERE g.folder_id IN (SELECT id FROM tree) ORDER BY g.folder_id, g.id
    ''', [folderId]);
    return rows.map(GameRecord.fromMap).toList();
  }

  Future<List<GameRecord>> search(String query) async {
    final q = '%${query.trim()}%';
    final rows = await (await db).query(
      'games',
      where: 'white LIKE ? OR black LIKE ? OR event LIKE ? OR site LIKE ? OR opening LIKE ? '
          'OR eco LIKE ? OR tags LIKE ? OR notes LIKE ?',
      whereArgs: List.filled(8, q),
      orderBy: 'updated_at DESC',
      limit: 200,
    );
    return rows.map(GameRecord.fromMap).toList();
  }

  Future<int> insertGame(GameRecord g) async {
    g.ensureIds();
    final map = g.toMap()..remove('id');
    final id = await (await db).insert('games', map);
    g.id = id;
    _touch();
    return id;
  }

  /// Identificadores de origem das partidas de uma pasta (com subpastas);
  /// [folderId] nulo = biblioteca inteira.
  Future<Set<String>> sourceIdsIn(int? folderId) async {
    if (folderId == null) {
      final rows = await (await db).rawQuery("SELECT source_id FROM games WHERE source_id != ''");
      return rows.map((r) => r['source_id'] as String).toSet();
    }
    return (await gamesDeep(folderId)).map((g) => g.sourceId).where((s) => s.isNotEmpty).toSet();
  }

  /// Preenche os identificadores das partidas antigas (uma vez, depois da atualização).
  Future<void> backfillIds() async {
    final d = await db;
    final rows = await d.query('games', where: "source_id = '' OR uid = ''");
    if (rows.isEmpty) return;
    final batch = d.batch();
    for (final r in rows) {
      final g = GameRecord.fromMap(r)..ensureIds();
      batch.update('games', {'source_id': g.sourceId, 'uid': g.uid}, where: 'id = ?', whereArgs: [g.id]);
    }
    await batch.commit(noResult: true);
  }

  /// Só o ritmo de uma partida (sem refazer o índice de posições).
  Future<void> setGameSpeed(int id, String speed) async {
    await (await db).update('games', {'speed': speed}, where: 'id = ?', whereArgs: [id]);
    _touch();
  }

  Future<void> updateGame(GameRecord g, {bool touch = true}) async {
    if (touch) g.updatedAt = DateTime.now().millisecondsSinceEpoch;
    // os lances podem ter mudado: o índice de posições desta partida é refeito depois
    await (await db).update('games', g.toMap()..['pos_indexed'] = 0, where: 'id = ?', whereArgs: [g.id]);
    _touch();
  }

  /// Partidas ainda sem índice de posições (entre [ids], ou todas se nulo).
  Future<List<int>> unindexedGames({Iterable<int>? ids, int limit = 400}) async {
    final d = await db;
    if (ids == null) {
      final rows = await d.query('games', columns: ['id'], where: 'pos_indexed = 0', limit: limit);
      return [for (final r in rows) r['id'] as int];
    }
    final all = ids.toList();
    final out = <int>[];
    for (var i = 0; i < all.length; i += 500) {
      final part = all.sublist(i, math.min(i + 500, all.length));
      final rows = await d.query('games',
          columns: ['id'], where: 'pos_indexed = 0 AND id IN (${List.filled(part.length, '?').join(',')})', whereArgs: part);
      out.addAll(rows.map((r) => r['id'] as int));
    }
    return out;
  }

  /// Grava o índice de posições de algumas partidas (substitui o anterior delas).
  Future<void> savePositions(Map<int, List<(int, int, String)>> byGame) async {
    final d = await db;
    await d.transaction((txn) async {
      final b = txn.batch();
      for (final e in byGame.entries) {
        b.delete('positions', where: 'game_id = ?', whereArgs: [e.key]);
        for (final (ply, pos, san) in e.value) {
          b.insert('positions', {'game_id': e.key, 'ply': ply, 'pos': pos, 'san': san});
        }
        b.update('games', {'pos_indexed': 1}, where: 'id = ?', whereArgs: [e.key]);
      }
      await b.commit(noResult: true);
    });
  }

  /// Linhas do índice numa posição: (partida, lance jogado ali; '' = a partida terminou ali).
  Future<List<(int, String)>> positionRows(int pos) async {
    final rows = await (await db).rawQuery('SELECT game_id, san FROM positions WHERE pos = ?', [pos]);
    return [for (final r in rows) (r['game_id'] as int, r['san'] as String)];
  }

  Future<void> markOpened(int id) async {
    await (await db).update(
      'games',
      {'opened_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteGame(int id) async {
    await (await db).delete('games', where: 'id = ?', whereArgs: [id]);
    _touch();
  }

  Future<void> moveGame(int id, int? folderId) async {
    await (await db).update('games', {'folder_id': folderId}, where: 'id = ?', whereArgs: [id]);
    _touch();
  }

  Future<void> moveFolder(int id, int? parentId) async {
    await (await db).update('folders', {'parent_id': parentId}, where: 'id = ?', whereArgs: [id]);
    _touch();
  }

  Future<String?> folderName(int? id) async {
    if (id == null) return null;
    return (await folder(id))?.name;
  }
}
