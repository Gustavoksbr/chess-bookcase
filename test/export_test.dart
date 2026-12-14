import 'package:chess_bookcase/db/library_db.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/library_actions.dart';
import 'package:chess_bookcase/online_import.dart' show splitPgnGames;
import 'package:flutter_test/flutter_test.dart';

import 'support/test_db.dart';

// Exportar uma pasta inteira: todas as partidas (e subpastas) vão no arquivo, e o
// próprio Rookcase lê o arquivo de volta recriando as pastas.

const pgn = '[Event "A"]\n[White "Ana"]\n[Black "Bia"]\n[Result "1-0"]\n\n1. e4 e5 2. Nf3 {bom lance} Nc6 1-0\n\n'
    '[Event "B"]\n[White "Bia"]\n[Black "Ana"]\n[Result "0-1"]\n\n1. d4 d5 (1... Nf6 2. c4) 2. c4 0-1\n\n';
const pgn2 = '[Event "C"]\n[White "Caio"]\n[Black "Ana"]\n[Result "1/2-1/2"]\n\n1. c4 e5 1/2-1/2\n';

void main() {
  setUpAll(setUpTestDb);

  test('exportar a pasta leva todas as partidas e as subpastas', () async {
    final db = LibraryDb.instance;
    final root = await db.insertFolder(Folder(name: 'Torneio'));
    final sub = await db.insertFolder(Folder(name: 'Rodada 2', parentId: root));
    await importPgnText(pgn, root);
    await importPgnText(pgn2, sub);
    final games = await db.gamesDeep(root);
    expect(games, hasLength(3));

    final text = await gamesPgnText(games, relativeTo: root, keepFolders: true);
    expect(splitPgnGames(text), hasLength(3));
    expect(text, contains('bom lance'));
    expect(text, contains('(1... Nf6 2. c4)'));

    // importar o arquivo de volta (numa pasta nova) recria a subpasta
    final back = await db.insertFolder(Folder(name: 'Reimportado'));
    await importPgnText(text, back);
    final again = await db.gamesDeep(back);
    expect(again, hasLength(3));
    final subs = await db.subfolders(back);
    expect(subs.map((s) => s.folder.name), contains('Rodada 2'));
  });
}
