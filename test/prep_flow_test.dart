import 'package:chess_bookcase/db/library_db.dart';
import 'package:chess_bookcase/db/models.dart';
import 'package:chess_bookcase/prep/opponents.dart';
import 'package:chess_bookcase/prep/prep_filter.dart';
import 'package:chess_bookcase/prep/views.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/test_db.dart';

// Fluxos da preparação com o banco de verdade e um Lichess falso (sem internet).

String game(String id, String white, String black, String result, String moves,
        {String speed = 'blitz', String date = '2026.03.01', String time = '12:00:00', bool rated = true}) =>
    '[Event "${rated ? 'Rated' : 'Casual'} $speed game"]\n[Site "https://lichess.org/$id"]\n'
    '[Date "$date"]\n[UTCDate "$date"]\n[UTCTime "$time"]\n[White "$white"]\n[Black "$black"]\n'
    '[Result "$result"]\n[WhiteElo "2000"]\n[BlackElo "1900"]\n[TimeControl "${speed == 'rapid' ? '600+0' : '180+0'}"]\n\n$moves $result\n\n';

final pgns = [
  game('g0000001', 'fulano', 'a', '1-0', '1. e4 e5 2. Nf3 Nc6 3. Bb5 a6', time: '12:00:03'),
  game('g0000002', 'b', 'fulano', '0-1', '1. d4 Nf6 2. c4 e6 3. Nc3 Bb4', time: '12:00:02'),
  game('g0000003', 'fulano', 'c', '1/2-1/2', '1. e4 c5 2. Nf3 d6 3. d4 cxd4', time: '12:00:01'),
];

/// Lichess falso: devolve as partidas e conta as chamadas.
int calls = 0;
MockClient fakeLichess(List<String> games) => MockClient((req) async {
      calls++;
      if (req.url.path.startsWith('/api/games/user/')) {
        return http.Response(games.join(), 200, headers: {'content-type': 'application/x-chess-pgn'});
      }
      return http.Response('not found', 404);
    });

Future<void> runDownload(Folder f, MockClient client) async {
  await http.runWithClient(() async {
    PrepDownloads.instance.start(f);
    for (var i = 0; i < 600 && PrepDownloads.instance.isRunning(f.id!); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }, () => client);
}

void main() {
  late LibraryDb db;
  setUpAll(() async {
    await setUpTestDb();
    db = LibraryDb.instance;
  });

  test('baixar, não duplicar ao atualizar, lembrar apagadas e restaurar', () async {
    final opp = await createOpponent(null, 'Fulano');
    final src = await addSource(opp, 'lichess', 'fulano', PrepFilter());
    await runDownload(opp, fakeLichess(pgns));
    var games = await db.gamesDeep(src.id!);
    expect(games, hasLength(3));
    expect(PrepDownloads.instance.stateOf(opp.id!)?.errors ?? const [], isEmpty);

    // cor do oponente gravada em cada partida
    final folders = {for (final f in await db.allFolders()) f.id!: f};
    final colors = {for (final g in games) g.white: colorOfGame(g, folders)};
    expect(colors['fulano'], 'white');
    expect(colors['b'], 'black');

    // atualizar de novo não duplica (o cursor guarda até onde baixou; força rever tudo)
    final s2 = (await db.folder(src.id!))!;
    setFolderMeta(s2, folderMeta(s2)..remove('cursor'));
    await db.updateFolder(s2);
    await runDownload(opp, fakeLichess(pgns));
    expect(await db.gamesDeep(src.id!), hasLength(3));

    // apagar uma partida: não volta no próximo Atualizar
    games = await db.gamesDeep(src.id!);
    await deleteGameRemembering(games.first);
    final s3 = (await db.folder(src.id!))!;
    expect(ignoredCount(s3), 1);
    setFolderMeta(s3, folderMeta(s3)..remove('cursor'));
    await db.updateFolder(s3);
    await runDownload(opp, fakeLichess(pgns));
    expect(await db.gamesDeep(src.id!), hasLength(2));

    // restaurar as ignoradas traz de volta
    await restoreIgnored((await db.folder(src.id!))!);
    await runDownload(opp, fakeLichess(pgns));
    expect(await db.gamesDeep(src.id!), hasLength(3));
  });

  test('filtro de download (ritmo) e árvore só com as partidas das fontes', () async {
    final opp = await createOpponent(null, 'Ciclano');
    final src = await addSource(opp, 'lichess', 'fulano', PrepFilter(speeds: {'Rápido'}));
    final mixed = [...pgns, game('g0000004', 'fulano', 'd', '1-0', '1. c4 e5 2. Nc3 Nf6', speed: 'rapid', time: '12:00:00')];
    await runDownload(opp, fakeLichess(mixed));
    // o Lichess filtraria no servidor; aqui o falso manda tudo e o app filtra de novo
    final games = await db.gamesDeep(src.id!);
    expect(games.map((g) => g.speed).toSet(), {'Rápido'});

    // uma cópia na pasta Prep não entra na árvore do oponente
    final prep = (await db.subfolders(opp.id)).firstWhere((s) => s.folder.kind != 'source').folder;
    final copy = games.first.copy()..folderId = prep.id;
    copy.id = null;
    await db.insertGames([copy]);
    final folders = {for (final f in await db.allFolders()) f.id!: f};
    final tree = await treeGames((await db.folder(opp.id!))!, folders);
    expect(tree, hasLength(games.length));
  });

  test('trocar usuário apaga as partidas antigas; remover conta apaga a pasta', () async {
    final opp = await createOpponent(null, 'Beltrano');
    final src = await addSource(opp, 'lichess', 'fulano', PrepFilter());
    await runDownload(opp, fakeLichess(pgns));
    expect(await db.gamesDeep(src.id!), hasLength(3));
    await changeSourceUser((await db.folder(src.id!))!, 'outro');
    expect(await db.gamesDeep(src.id!), isEmpty);
    expect(SourceInfo.of((await db.folder(src.id!))!)!.user, 'outro');
    await removeSource((await db.folder(src.id!))!);
    expect(await db.folder(src.id!), isNull);
  });

  test('vistas salvas e filtro ativo', () async {
    final opp = await createOpponent(null, 'Vistas');
    final scope = await viewScope(opp);
    await saveView(scope, 'Blitz', PrepFilter(speeds: {'Blitz'}));
    final s = (await db.folder(scope.id!))!;
    expect(savedViews(s).map((v) => v.name), contains('Blitz'));
    await applyView(s, PrepFilter(speeds: {'Blitz'}));
    expect(activeViewName((await db.folder(scope.id!))!), 'Blitz');
    await deleteView((await db.folder(scope.id!))!, 'Blitz');
    expect(savedViews((await db.folder(scope.id!))!), isEmpty);
  });

  test('pausar no meio e continuar depois', () async {
    final opp = await createOpponent(null, 'Pausa');
    final src = await addSource(opp, 'lichess', 'fulano', PrepFilter());
    // o falso demora para responder: dá tempo de pedir a pausa
    final slow = MockClient((req) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return http.Response(pgns.join(), 200);
    });
    await http.runWithClient(() async {
      PrepDownloads.instance.start(opp);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      PrepDownloads.instance.pause(opp.id!);
      for (var i = 0; i < 200 && PrepDownloads.instance.isRunning(opp.id!); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }, () => slow);
    final st = PrepDownloads.instance.stateOf(opp.id!)!;
    expect(st.running, isFalse);
    // pausou (ou terminou antes da pausa, se o lote era pequeno): nada quebrado
    expect(st.errors, isEmpty);
    await runDownload(opp, fakeLichess(pgns));
    expect(await db.gamesDeep(src.id!), hasLength(3));
  });
}
