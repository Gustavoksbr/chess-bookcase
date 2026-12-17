import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../chess/openings.dart';
import '../chess/pgn_io.dart';
import '../crash_log.dart';
import '../db/library_db.dart';
import '../db/models.dart';
import '../online_import.dart' show splitPgnGames;
import 'otb.dart';
import 'otb_search.dart';
import 'position_index.dart' show PositionIndexer;
import 'prep_filter.dart';
import '../i18n.dart';

const kChesscom = 'Chess.com';
const kLichess = 'Lichess';
const kWhite = 'Brancas';
const kBlack = 'Pretas';

/// Subpasta comum criada em cada oponente para as suas linhas.
const kPrepFolder = 'Prep';

/// Cabeçalho gravado na partida: cor que o jogador estudado jogou nela.
const kSubjectHeader = 'BookcaseSubject';

const _ua = 'Rookcase (Android app; github.com/Gustavoksbr/rookcase)';

String siteLabel(String site) => switch (site) {
      'chesscom' => 'Chess.com',
      'otb' => 'FIDE',
      _ => 'Lichess',
    };

/// Uma fonte de partidas: uma conta no Chess.com ou no Lichess. É uma pasta
/// especial (kind 'source'), só leitura, dentro da pasta do oponente.
class SourceInfo {
  SourceInfo(this.site, this.user);
  final String site; // 'chesscom' | 'lichess' | 'otb' (presencial; user = ID FIDE)
  final String user;

  static SourceInfo? of(Folder f) {
    if (f.kind != 'source') return null;
    final m = folderMeta(f);
    return SourceInfo('${m['site'] ?? ''}', '${m['user'] ?? ''}');
  }

  String get label => siteLabel(site);
  String get folderName => site == 'otb' ? 'FIDE ($user)' : '$label ($user)';
  bool get isOtb => site == 'otb';
}

// ------------------------------------------------------------ presencial

/// Cria a fonte "Presencial" ligada a um jogador FIDE.
Future<Folder> addOtbSource(Folder opponent, FidePlayer p, PrepFilter filter) async {
  final s = Folder(parentId: opponent.id, name: SourceInfo('otb', '${p.id}').folderName, kind: 'source', color: 5);
  setFolderMeta(s, {'site': 'otb', 'user': '${p.id}', 'name': p.name, 'dl_filter': filter.toJson(), 'tours': []});
  await LibraryDb.instance.insertFolder(s);
  return s;
}

/// Torneios achados pela busca automática (Lichess e chess-results).
List<FoundTour> otbFound(Folder source) => [
      for (final f in (folderMeta(source)['found'] as List?) ?? const [])
        if (f is Map) FoundTour.fromJson(f)
    ];

/// Transmissões do Lichess acompanhadas por esta fonte.
List<BroadcastTour> otbTours(Folder source) => [
      for (final t in (folderMeta(source)['tours'] as List?) ?? const [])
        if (t is Map) BroadcastTour('${t['id']}', '${t['name'] ?? t['id']}', null)
    ];

Future<void> setOtbTours(Folder source, List<BroadcastTour> tours) async {
  final m = folderMeta(source);
  m['tours'] = [
    for (final t in tours) {'id': t.id, 'name': t.name}
  ];
  setFolderMeta(source, m);
  await LibraryDb.instance.updateFolder(source);
}

/// Importa um PGN (arquivo, colado, do organizador) para a fonte presencial.
/// Entram só as partidas em que o jogador aparece (pelo ID FIDE ou pelo nome).
/// Devolve (novas, já existiam, sem ele).
Future<(int, int, int)> importOtbPgn(Folder source, String text) async {
  final m = folderMeta(source);
  final id = int.tryParse('${m['user']}') ?? 0;
  final name = '${m['name'] ?? ''}';
  final items = <(String, String)>[];
  var notHim = 0;
  for (final g in splitPgnGames(text)) {
    final side = otbSide(g, id, name);
    if (side.isEmpty) {
      notHim++;
    } else {
      items.add((g, side));
    }
  }
  final parsed = await _parseInIsolate(items, '', Openings.instance.raw);
  final db = LibraryDb.instance;
  final known = await db.sourceIdsIn(source.id);
  final ignored = ((m['ignored'] as List?) ?? const []).map((e) => '$e').toSet();
  final fresh = <GameRecord>[];
  var dup = 0;
  for (final (rec, _, _) in parsed) {
    final k = gameKey(rec);
    if (known.contains(k) || ignored.contains(k)) {
      dup++;
      continue;
    }
    known.add(k);
    rec.folderId = source.id;
    fresh.add(rec);
  }
  await db.insertGames(fresh);
  if (fresh.isNotEmpty) PositionIndexer.instance.catchUp();
  return (fresh.length, dup, notHim);
}

/// Filtro de download da fonte (a cor faz parte dele).
PrepFilter sourceFilter(Folder source) => PrepFilter.fromJson(folderMeta(source)['dl_filter']);

void setSourceFilter(Folder source, PrepFilter f) {
  final m = folderMeta(source);
  m['dl_filter'] = f.toJson();
  setFolderMeta(source, m);
}

/// Assinatura do filtro de download (inclui a cor).
String siteSignature(PrepFilter f) => jsonEncode(f.toJson());

/// O filtro mudou desde o último download completo desta fonte?
bool sourceFilterChanged(Folder source) {
  final d = folderMeta(source)['downloaded'];
  return d is String && d != siteSignature(sourceFilter(source));
}

/// Chave para não importar a mesma partida duas vezes.
String gameKey(GameRecord g) => (g..ensureIds()).sourceId;

/// Cor que o jogador estudado jogou na partida (nas suas pastas, a sua cor).
/// De que site veio a partida: o da fonte em que ela está ('lichess', 'chesscom',
/// 'otb'), ou null fora de uma fonte.
String? siteOfGame(GameRecord g, Map<int, Folder> folders) {
  var f = folders[g.folderId];
  for (var i = 0; f != null && i < 8; i++) {
    if (f.kind == 'source') return SourceInfo.of(f)?.site;
    f = f.parentId == null ? null : folders[f.parentId!];
  }
  return null;
}

String colorOfGame(GameRecord g, Map<int, Folder> folders) {
  final s = g.header(kSubjectHeader);
  if (s == 'white' || s == 'black') return s!;
  final name = folders[g.folderId]?.name; // pastas do formato antigo
  if (name == kWhite) return 'white';
  if (name == kBlack) return 'black';
  return g.mySide;
}

void setSubject(GameRecord g, String side) {
  final lines = g.extraHeaders
      .split('\n')
      .where((l) => l.isNotEmpty && !l.startsWith('$kSubjectHeader\t'))
      .toList()
    ..add('$kSubjectHeader\t$side');
  g.extraHeaders = lines.join('\n');
}

/// Pasta-fonte (ou oponente) onde fica a partida, se houver.
Future<Folder?> sourceFolderOf(GameRecord g) async {
  if (g.folderId == null) return null;
  final f = await LibraryDb.instance.folder(g.folderId!);
  return f != null && f.kind == 'source' ? f : null;
}

// --------------------------------------------------------- contas e fontes

/// Confere se a conta existe. Devolve um resumo para a pessoa confirmar
/// (ex.: "Fulano · blitz 1850 · rapid 1920") ou lança um erro legível.
Future<String> verifyAccount(String site, String user, {http.Client? client}) async {
  final c = client ?? http.Client();
  final u = user.trim();
  try {
    if (site == 'lichess') {
      final r = await c.get(Uri.https('lichess.org', '/api/user/$u'), headers: {'User-Agent': _ua})
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 404) throw const AccountError('Essa conta não existe no Lichess.');
      if (r.statusCode != 200) throw AccountError('O Lichess respondeu com erro ${r.statusCode}.');
      final j = jsonDecode(r.body) as Map;
      if (j['disabled'] == true) throw const AccountError('Essa conta do Lichess está desativada.');
      final perfs = (j['perfs'] as Map?) ?? {};
      final parts = <String>['${j['username'] ?? u}'];
      final country = (j['profile'] as Map?)?['flag'] ?? (j['profile'] as Map?)?['country'];
      if (country != null) parts.add('$country');
      for (final k in ['blitz', 'rapid', 'classical']) {
        final p = perfs[k];
        if (p is Map && (p['games'] ?? 0) > 0) parts.add('$k ${p['rating']}');
      }
      final n = (j['count'] as Map?)?['all'];
      if (n != null) parts.add('$n partidas');
      return parts.join(' · ');
    } else {
      final lu = u.toLowerCase();
      final r = await c.get(Uri.https('api.chess.com', '/pub/player/$lu'), headers: {'User-Agent': _ua})
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 404 || r.statusCode == 410) throw const AccountError('Essa conta não existe no Chess.com.');
      if (r.statusCode != 200) throw AccountError('O Chess.com respondeu com erro ${r.statusCode}.');
      final j = jsonDecode(r.body) as Map;
      final parts = <String>['${j['username'] ?? u}${j['name'] != null ? ' (${j['name']})' : ''}'];
      final country = '${j['country'] ?? ''}';
      if (country.contains('/country/')) parts.add(country.split('/').last);
      try {
        final st = await c.get(Uri.https('api.chess.com', '/pub/player/$lu/stats'), headers: {'User-Agent': _ua})
            .timeout(const Duration(seconds: 20));
        if (st.statusCode == 200) {
          final s = jsonDecode(st.body) as Map;
          for (final k in ['blitz', 'rapid', 'daily']) {
            final last = (s['chess_$k'] as Map?)?['last'];
            if (last is Map) parts.add('$k ${last['rating']}');
          }
        }
      } catch (_) {}
      return parts.join(' · ');
    }
  } on AccountError {
    rethrow;
  } catch (_) {
    throw const AccountError('Sem conexão para conferir a conta.');
  } finally {
    if (client == null) c.close();
  }
}

class AccountError implements Exception {
  const AccountError(this.message);
  final String message;
  bool get offline => message.startsWith('Sem conexão');
  @override
  String toString() => message;
}

/// Cria a pasta do oponente; as contas entram depois com [addSource].
Future<Folder> createOpponent(int? parentId, String name) async {
  final f = Folder(parentId: parentId, name: name, kind: 'opponent', color: 5);
  await LibraryDb.instance.insertFolder(f);
  await LibraryDb.instance.ensureFolder(f.id, kPrepFolder);
  return f;
}

Future<Folder> addSource(Folder opponent, String site, String user, PrepFilter filter) async {
  final s = Folder(parentId: opponent.id, name: SourceInfo(site, user).folderName, kind: 'source', color: 5);
  setFolderMeta(s, {'site': site, 'user': user, 'dl_filter': filter.toJson()});
  await LibraryDb.instance.insertFolder(s);
  return s;
}

Future<List<Folder>> sourcesOf(Folder opponent) async {
  final subs = await LibraryDb.instance.subfolders(opponent.id);
  return subs.map((e) => e.folder).where((f) => f.kind == 'source').toList();
}

/// Troca a conta: apaga as partidas da conta anterior, zera o progresso e as ignoradas.
Future<void> changeSourceUser(Folder source, String user) async {
  final db = LibraryDb.instance;
  await db.deleteGamesIn(source.id!);
  final m = folderMeta(source);
  m
    ..['user'] = user
    ..remove('cursor')
    ..remove('downloaded')
    ..remove('ignored');
  setFolderMeta(source, m);
  source.name = SourceInfo('${m['site']}', user).folderName;
  await db.updateFolder(source);
}

/// Remove a fonte e as partidas dela.
Future<void> removeSource(Folder source) async {
  await LibraryDb.instance.deleteFolder(source.id!); // as partidas saem junto (cascade)
}

/// Apaga uma partida; se estiver numa fonte, ela não volta no próximo Atualizar.
Future<void> deleteGameRemembering(GameRecord g) async {
  final db = LibraryDb.instance;
  final f = await sourceFolderOf(g);
  if (f != null) {
    final m = folderMeta(f);
    final list = ((m['ignored'] as List?) ?? const []).map((e) => '$e').toSet()..add(gameKey(g));
    m['ignored'] = list.toList();
    setFolderMeta(f, m);
    await db.updateFolder(f);
  }
  await db.deleteGame(g.id!);
}

int ignoredCount(Folder source) => ((folderMeta(source)['ignored'] as List?) ?? const []).length;

/// Esquece as ignoradas e revisita tudo no próximo Atualizar.
Future<void> restoreIgnored(Folder source) async {
  final m = folderMeta(source)
    ..remove('ignored')
    ..remove('cursor');
  setFolderMeta(source, m);
  await LibraryDb.instance.updateFolder(source);
}

/// Converte os oponentes do formato antigo (subpastas Chess.com/Lichess com
/// Brancas/Pretas) em fontes especiais. Pode rodar várias vezes.
Future<void> migrateOldOpponents() async {
  final db = LibraryDb.instance;
  final all = await db.allFolders();
  for (final opp in all.where((f) => f.isOpponent)) {
    final om = folderMeta(opp);
    for (final (site, label) in [('chesscom', kChesscom), ('lichess', kLichess)]) {
      final old = all.where((f) => f.parentId == opp.id && f.kind == '' && f.name == label).firstOrNull;
      if (old == null) continue;
      final user = '${om[site] ?? ''}'.trim();
      final m = <String, dynamic>{
        'site': site,
        'user': user,
        'dl_filter': siteFilter(opp, site).toJson(),
        if (om['cursor_$site'] != null) 'cursor': om['cursor_$site'],
        if (om['downloaded_$site'] != null) 'downloaded': om['downloaded_$site'],
      };
      old
        ..kind = 'source'
        ..name = user.isEmpty ? label : SourceInfo(site, user).folderName;
      setFolderMeta(old, m);
      await db.updateFolder(old);
      for (final sub in all.where((f) => f.parentId == old.id)) {
        final side = sub.name == kWhite ? 'white' : sub.name == kBlack ? 'black' : '';
        if (side.isEmpty) continue;
        for (final g in await db.games(sub.id)) {
          setSubject(g, side);
          g.folderId = old.id;
          await db.updateGame(g, touch: false);
        }
        await db.deleteFolder(sub.id!);
      }
    }
  }
}

// ------------------------------------------------------------- downloads

/// Estado do download de uma pasta (oponente ou fonte).
class DownloadState {
  DownloadState([this.label = '']);

  /// Nome do oponente (ou da fonte), para a notificação.
  String label;

  /// Pasta que começou o download (o oponente ou a fonte), para retomar.
  int rootId = 0;

  /// Progresso do oponente inteiro, quando esta é uma das fontes dele (não vai no JSON).
  DownloadState? parent;

  String get summary => errors.isEmpty
      ? 'Concluído: $added nova(s)${skipped > 0 ? ', $skipped já salvas' : ''}'
          '${unidentified > 0 ? ' · $unidentified sem o jogador identificado' : ''}'
      : 'Parou com erro ($added salvas). Toque em Atualizar para continuar.';
  bool running = true;
  bool pauseRequested = false;
  bool paused = false;
  int added = 0;
  int skipped = 0;
  int unidentified = 0;
  String message = 'Começando…';
  final errors = <String>[];

  Map<String, dynamic> toJson() => {
        'label': label,
        'rootId': rootId,
        'running': running,
        'pauseRequested': pauseRequested,
        'paused': paused,
        'added': added,
        'skipped': skipped,
        'unidentified': unidentified,
        'message': message,
        'errors': errors,
      };

  factory DownloadState.fromJson(Map<String, dynamic> j) => DownloadState('${j['label'] ?? ''}')
    ..rootId = (j['rootId'] as num?)?.toInt() ?? 0
    ..running = j['running'] == true
    ..pauseRequested = j['pauseRequested'] == true
    ..paused = j['paused'] == true
    ..added = (j['added'] as num?)?.toInt() ?? 0
    ..skipped = (j['skipped'] as num?)?.toInt() ?? 0
    ..unidentified = (j['unidentified'] as num?)?.toInt() ?? 0
    ..message = '${j['message'] ?? ''}'
    ..errors.addAll(((j['errors'] as List?) ?? const []).map((e) => '$e'));
}

/// Ponte do app para o serviço de download (implementada em download_service.dart).
abstract class DownloadRemote {
  /// Garante o serviço rodando e manda baixar; false se não deu para usar o serviço.
  Future<bool> start(int folderId);
  void send(Map<String, dynamic> msg);
}

class _Paused implements Exception {
  const _Paused();
}

/// Uma partida já convertida (fora da tela principal): registro, cor do jogador e horário.
typedef _Parsed = (GameRecord rec, String side, int? time);

/// Converte um lote de PGNs em partidas. Roda em outro isolate, para a tela não travar.
/// [items]: (pgn, cor do jogador ou '' para descobrir pelos nomes).
List<_Parsed> _parseBatch(List<(String, String)> items, String userLower, String openingsTsv) {
  Openings.instance.loadFromText(openingsTsv);
  final out = <_Parsed>[];
  for (final (pgn, knownSide) in items) {
    for (final pg in parseManyPgn(pgn)) {
      try {
        final side = knownSide == '?'
            ? ''
            : knownSide.isNotEmpty
            ? knownSide
            : (pg.headers['White'] ?? '').toLowerCase() == userLower
                ? 'white'
                : (pg.headers['Black'] ?? '').toLowerCase() == userLower
                    ? 'black'
                    : '';
        final rec = recordFromPgn(pg);
        if (side.isNotEmpty) setSubject(rec, side);
        out.add((rec, side, _gameTime(pg)));
      } catch (_) {
        // partida com PGN inválido: pula
      }
    }
  }
  return out;
}

/// Função de nível superior: o isolate recebe só estes argumentos (nada da tela).
Future<List<_Parsed>> _parseInIsolate(List<(String, String)> items, String userLower, String tsv) =>
    Isolate.run(() => _parseBatch(items, userLower, tsv));

int? _gameTime(PgnGame<PgnNodeData> pg) {
  final d = RegExp(r'^(\d{4})\.(\d{2})\.(\d{2})$').firstMatch(pg.headers['UTCDate'] ?? '');
  final t = RegExp(r'^(\d{2}):(\d{2}):(\d{2})$').firstMatch(pg.headers['UTCTime'] ?? '');
  if (d == null) return null;
  return DateTime.utc(int.parse(d.group(1)!), int.parse(d.group(2)!), int.parse(d.group(3)!),
          t == null ? 0 : int.parse(t.group(1)!), t == null ? 0 : int.parse(t.group(2)!),
          t == null ? 0 : int.parse(t.group(3)!))
      .millisecondsSinceEpoch;
}

/// Downloads em segundo plano: a rede, a leitura dos PGNs e a gravação não prendem a tela.
/// Fila de uma só vaga: o que for pedido enquanto ocupada espera a vez.
class _Lock {
  Future<void> _last = Future.value();
  int _waiting = 0;
  bool get busy => _waiting > 0;

  Future<T> run<T>(Future<T> Function() f) {
    _waiting++;
    final prev = _last;
    final done = Completer<void>();
    _last = done.future;
    return prev.then((_) => f()).whenComplete(() {
      _waiting--;
      done.complete();
    });
  }
}

/// Uma requisição por vez ao Lichess (a regra deles), somando todas as fontes.
final _lichessLock = _Lock();

class PrepDownloads extends ChangeNotifier {
  PrepDownloads._();
  static final PrepDownloads instance = PrepDownloads._();

  final Map<int, DownloadState> _states = {};

  DownloadState? stateOf(int folderId) => _states[folderId];
  bool isRunning(int folderId) => _states[folderId]?.running ?? false;
  bool isPaused(int folderId) => _states[folderId]?.paused ?? false;

  /// Pausa depois do lote atual; o progresso fica salvo e "Continuar" retoma dali.
  /// Quem executa os downloads de verdade. No app, ele manda para o serviço em segundo
  /// plano (com notificação); no serviço, [remote] fica nulo e o trabalho roda aqui.
  DownloadRemote? remote;

  /// Estados vindos do serviço (o app só mostra).
  void applyRemote(Map<String, dynamic> states) {
    _states
      ..clear()
      ..addAll({
        for (final e in states.entries)
          if (int.tryParse(e.key) != null && e.value is Map)
            int.parse(e.key): DownloadState.fromJson(Map<String, dynamic>.from(e.value as Map))
      });
    notifyListeners();
  }

  /// Todos os estados, para mandar ao app (chave = id da pasta).
  Map<String, dynamic> snapshot() => {for (final e in _states.entries) '${e.key}': e.value.toJson()};

  /// Um estado por download (o do oponente, não o de cada fonte dele).
  Iterable<DownloadState> get allStates => _states.entries.where((e) => e.value.rootId == e.key).map((e) => e.value);

  void pause(int folderId) {
    if (remote != null) {
      remote!.send({'cmd': 'pause', 'id': folderId});
      return;
    }
    final st = _states[folderId];
    if (st == null || !st.running) return;
    st.pauseRequested = true;
    st.message = 'Pausando…';
    notifyListeners();
  }

  /// [f] é o oponente (atualiza todas as fontes dele) ou uma fonte só.
  void start(Folder f) {
    if (isRunning(f.id!)) return;
    final rem = remote;
    if (rem != null) {
      // mostra "Começando…" já, e o serviço assume
      _states[f.id!] = DownloadState(f.name);
      notifyListeners();
      rem.start(f.id!).then((ok) {
        if (!ok) {
          // sem serviço (ex.: o Android recusou): baixa aqui mesmo, com o app aberto
          remote = null;
          _states.remove(f.id!);
          start(f);
          remote = rem;
        }
      });
      return;
    }
    final st = DownloadState(f.name)..rootId = f.id!;
    _states[f.id!] = st;
    notifyListeners();
    (() async {
      final sources = f.kind == 'source' ? [f] : await sourcesOf(f);
      if (sources.isEmpty) {
        st.message = 'Nenhuma conta: adicione uma do Chess.com ou do Lichess.';
        return;
      }
      if (f.kind == 'source' && f.parentId != null) {
        _states[f.parentId!] = st;
        final parent = await LibraryDb.instance.folder(f.parentId!);
        if (parent != null) st.label = parent.name;
      }
      // cada fonte tem o próprio progresso; o do oponente soma todas
      final children = <Folder, DownloadState>{};
      for (final s in sources) {
        final c = f.kind == 'source'
            ? st
            : (DownloadState(s.name)
              ..rootId = f.id!
              ..parent = st
              ..message = 'Começando…');
        children[s] = c;
        _states[s.id!] = c;
      }
      notifyListeners();
      // as fontes baixam ao mesmo tempo (sites diferentes). Só o Lichess pede uma
      // requisição por vez: a conta do Lichess e a parte do Lichess da fonte FIDE se revezam.
      await Future.wait([
        for (final e in children.entries)
          (() async {
            final info = SourceInfo.of(e.key);
            if (info?.site == 'lichess') {
              await _lichessLock.run(() => _runSource(e.key, e.value));
            } else {
              await _runSource(e.key, e.value);
            }
            if (!identical(e.value, st)) {
              e.value
                ..running = false
                ..message = e.value.summary;
              notifyListeners();
            }
          })(),
      ]);
      st.message = st.summary;
    })()
        .catchError((Object e) {
      final kids = _states.values.where((c) => identical(c.parent, st) && c.running);
      if (e is _Paused) {
        for (final c in [st, ...kids]) {
          c
            ..paused = true
            ..running = false
            ..message = 'Pausado: ${c.added} nova(s) salvas até aqui. Toque em Continuar para seguir de onde parou.';
        }
      } else {
        st.errors.add(_msg(e));
        st.message = 'Parou com erro. Toque em Atualizar para continuar.';
      }
    }).whenComplete(() {
      for (final c in _states.values.where((c) => identical(c.parent, st))) {
        c.running = false;
      }
      st.running = false;
      notifyListeners();
      PositionIndexer.instance.catchUp(); // deixa a árvore pronta para abrir rápido
    });
  }

  Future<void> _runSource(Folder source, DownloadState st) async {
    final db = LibraryDb.instance;
    final info = SourceInfo.of(source)!;
    if (info.user.isEmpty) return;
    final filter = sourceFilter(source);
    final ignored = ((folderMeta(source)['ignored'] as List?) ?? const []).map((e) => '$e').toSet();
    final existing = {for (final g in await db.gamesDeep(source.id!)) gameKey(g): g};
    final client = http.Client();
    final label = info.folderName;
    final tsv = Openings.instance.raw;
    final userLower = info.user.toLowerCase();
    var lastNotify = DateTime.now();

    final up = st.parent;
    void tick(String msg) {
      st.message = msg;
      up?.message = msg;
      final now = DateTime.now();
      if (now.difference(lastNotify).inMilliseconds > 300) {
        lastNotify = now;
        notifyListeners();
      }
    }

    void checkPause() {
      if (st.pauseRequested || (up?.pauseRequested ?? false)) throw const _Paused();
    }

    /// Converte (fora da tela), filtra, ignora repetidas e grava tudo numa transação.
    Future<List<_Parsed>> save(List<(String, String)> items) async {
      if (items.isEmpty) return const [];
      final parsed = await _parseInIsolate(items, userLower, tsv);
      final fresh = <GameRecord>[];
      for (final (rec, side, _) in parsed) {
        if (side.isEmpty) {
          st.unidentified++;
          up?.unidentified++;
          continue;
        }
        if (!filter.matches(rec, side, lenientSpeed: info.site == 'otb')) continue;
        final k = gameKey(rec);
        if (ignored.contains(k)) continue;
        final old = existing[k];
        if (old != null) {
          // completa dados de partidas baixadas por versões antigas
          if ((old.speed.isEmpty && rec.speed.isNotEmpty) || (isRated(old) == null && isRated(rec) != null)) {
            old
              ..speed = rec.speed
              ..timeInitial = rec.timeInitial
              ..timeIncrement = rec.timeIncrement
              ..extraHeaders = rec.extraHeaders;
            await db.updateGame(old, touch: false);
          }
          st.skipped++;
          up?.skipped++;
          continue;
        }
        rec.folderId = source.id;
        existing[k] = rec;
        fresh.add(rec);
      }
      await db.insertGames(fresh);
      st.added += fresh.length;
      up?.added += fresh.length;
      tick(tr('$label: ${st.added} nova(s)…'));
      return parsed;
    }

    try {
      if (info.site == 'chesscom') {
        await _chesscom(client, source.id!, info.user, filter, save, tick, checkPause);
      } else if (info.isOtb) {
        await _otb(client, source, save, tick, checkPause);
      } else {
        await _lichess(client, source.id!, info.user, filter, save, tick, checkPause);
      }
      final fresh = await db.folder(source.id!);
      if (fresh != null) {
        final m = folderMeta(fresh);
        m['downloaded'] = siteSignature(filter);
        setFolderMeta(fresh, m);
        await db.updateFolder(fresh);
      }
    } on _Paused {
      rethrow;
    } catch (e, trace) {
      st.errors.add('$label: ${_msg(e, trace)}');
      up?.errors.add('$label: ${_msg(e, trace)}');
    } finally {
      client.close();
    }
  }

  static String _msg(Object e, [StackTrace? st]) => friendlyError(e, st);

  /// Marcadores de progresso (para retomar um download interrompido sem baixar tudo de novo).
  Future<Map<String, dynamic>> _cursor(int folderId, PrepFilter filter) async {
    final f = await LibraryDb.instance.folder(folderId);
    final c = f == null ? null : folderMeta(f)['cursor'];
    if (c is Map<String, dynamic> && c['sig'] == siteSignature(filter)) return c;
    return {'sig': siteSignature(filter)};
  }

  Future<void> _saveCursor(int folderId, Map<String, dynamic> cursor) async {
    final db = LibraryDb.instance;
    final f = await db.folder(folderId);
    if (f == null) return;
    final m = folderMeta(f);
    m['cursor'] = cursor;
    setFolderMeta(f, m);
    await db.updateFolder(f);
  }

  Future<String> _get(http.Client c, Uri uri) async {
    final res = await c.get(uri, headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 60));
    if (res.statusCode == 404) throw Exception('usuário não encontrado');
    if (res.statusCode == 429) throw Exception('muitas requisições, tente daqui a pouco');
    if (res.statusCode != 200) throw Exception('erro ${res.statusCode}');
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  /// Presencial: procura sozinho (Lichess e chess-results, como o FIDE Tree) e baixa
  /// também as transmissões escolhidas à mão. Guarda só as partidas dele (ID FIDE; sem
  /// ID, pelo nome), sem repetir a mesma partida vinda de dois sites.
  Future<void> _otb(http.Client c, Folder source, Future<List<_Parsed>> Function(List<(String, String)>) save,
      void Function(String) tick, void Function() checkPause) async {
    final db = LibraryDb.instance;
    final m0 = folderMeta(source);
    final id = int.tryParse('${m0['user']}') ?? 0;
    final name = '${m0['name'] ?? ''}';
    final now = DateTime.now().millisecondsSinceEpoch;
    // torneios já conferidos: os antigos não são baixados de novo; os vistos há menos de
    // 30 dias são revistos (podem estar em andamento)
    final seen = Map<String, int>.from(((m0['auto_seen'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', (v as num).toInt())));
    final found = <String, FoundTour>{
      for (final f in (m0['found'] as List?) ?? const [])
        if (f is Map) '${f['key']}': FoundTour.fromJson(f)
    };
    final keys = <String>{for (final k in (m0['otb_keys'] as List?) ?? const []) '$k'};
    final aliases = <String>{if (name.isNotEmpty) name, for (final a in (m0['aliases'] as List?) ?? const []) '$a'};
    final errors = <String, String>{};
    bool fresh(String key) => !seen.containsKey(key) || now - seen[key]! < const Duration(days: 30).inMilliseconds;

    // partidas dele por torneio nesta busca (o banco e a ficha somam; nada conta duas vezes)
    final got = <String, int>{};
    void count(String key, int n) {
      got[key] = (got[key] ?? 0) + n;
      final t = found[key];
      if (t != null && got[key]! > t.games) t.games = got[key]!;
    }

    Future<void> persist() async {
      final f = await db.folder(source.id!);
      if (f == null) return;
      final m = folderMeta(f);
      m['auto_seen'] = seen;
      m['found'] = [for (final t in found.values) t.toJson()];
      m['otb_keys'] = keys.toList();
      m['aliases'] = aliases.toList();
      m['auto_errors'] = errors;
      m['auto_at'] = DateTime.now().millisecondsSinceEpoch;
      setFolderMeta(f, m);
      await db.updateFolder(f);
    }

    String sideOf(String g) {
      for (final a in aliases) {
        final s = otbSide(g, id, a);
        if (s.isNotEmpty) return s;
      }
      return '';
    }

    /// Salva as partidas dele que ainda não tem; devolve quantas eram dele (novas ou não).
    Future<int> take(String text, {bool dropOnline = false, String speed = ''}) async {
      final items = <(String, String)>[];
      var his = 0;
      for (var g in splitPgnGames(text)) {
        // o PGN do chess-results quase nunca diz o ritmo: vale o do torneio
        if (speed.isNotEmpty && speed != '-' && !g.contains('[TimeControl ')) g = '[BookcaseSpeed "$speed"]\n$g';
        if (isOddVariant(g) || (dropOnline && isOnlineGame(g))) continue;
        final side = sideOf(g);
        if (side.isEmpty) continue;
        his++;
        if (keys.add(crossKey(g))) items.add((g, side));
      }
      if (items.isNotEmpty) await save(items);
      return his;
    }

    final (last, first, _) = nameParts(name);
    final manualDone = <String>{};

    /// Ritmo de um torneio do chess-results (uma consulta por torneio, guardada).
    Future<String> tourSpeed(ChessResults cr, FoundTour? t) async {
      if (t == null || t.source != 'chess-results') return '';
      if (t.speed.isNotEmpty) return t.speed;
      try {
        final (kind, _) = await cr.tournamentInfo(t.key.substring(3));
        t.speed = switch (kind) {
          'standard' => 'Clássico',
          'rapid' => 'Rápido',
          'blitz' => 'Blitz',
          _ => '-',
        };
      } on Exception catch (e) {
        if (e is _Paused) rethrow;
        return ''; // tenta de novo na próxima atualização
      }
      return t.speed;
    }

    Future<void> lichessPart() => _lichessLock.run(() async {
    // 1) Lichess: transmissões em que ele jogou (PGN com relógio e ID FIDE)
    if (id > 0) {
      try {
        tick(tr('FIDE: procurando transmissões no Lichess…'));
        final li = Lichess(c);
        final slug = name.replaceAll(',', ' ').trim().replaceAll(RegExp(r'\s+'), '_');
        final queries = [last, if (first.isNotEmpty && last.isNotEmpty) '$first $last'].where((q) => q.length >= 3).toList();
        final (tours, method) = await li.tours(id, slug, queries);
        var i = 0;
        for (final t in tours) {
          checkPause();
          i++;
          final key = 'li:${t.tourSlug}';
          final old = found[key];
          if (old != null && !fresh(key)) continue;
          if (old == null && method == 'search' && seen.containsKey(key)) continue; // candidato que já deu "não jogou"
          if (t.online || onlineRe.hasMatch('${t.tourSlug} ${t.name}')) {
            found[key] = FoundTour(key: key, name: t.name, source: 'lichess', url: 'https://lichess.org/broadcast/${t.tourSlug}', status: 'online', date: t.date);
            seen[key] = now;
            continue;
          }
          tick(tr('FIDE · Lichess: ${t.name} ($i de ${tours.length})…'));
          final pgns = await li.tourGames(t, id);
          seen.putIfAbsent(key, () => now);
          if (pgns == null) {
            found.remove(key); // ele não jogou este (candidato da busca por nome)
            continue;
          }
          final ft = found[key] = FoundTour(
              key: key,
              name: t.name,
              source: 'lichess',
              url: 'https://lichess.org/broadcast/${t.tourSlug}/${t.tourId ?? ''}',
              date: t.date,
              via: method == 'search' ? 'busca' : 'fide',
              pgn: true);
          if (t.online) {
            ft.status = 'online';
          } else {
            ft.games = await take(pgns.join('\n\n'), dropOnline: true);
            ft.status = ft.games > 0 ? 'ok' : 'none';
          }
          if (t.tourId != null) manualDone.add('li:${t.tourId}');
          if (i % 3 == 0 || ft.games > 0) await persist();
        }
      } on Exception catch (e) {
        if (e is _Paused) rethrow;
        errors['lichess'] = _msg(e);
      }
    }
    await persist();
    checkPause();

    });

    Future<void> chessResultsPart() async {
    // 2) chess-results: torneios dele (por ID FIDE e por nome), banco de partidas e fichas
    if (id > 0) {
      final cr = ChessResults(c);
      try {
        tick(tr('FIDE: procurando torneios no chess-results…'));
        void addTour(CrPlayerRow r, String via) {
          final key = 'cr:${r.tnr}';
          final old = found[key];
          final jr = junkReason(r.name, r.date);
          found[key] = FoundTour(
            key: key,
            name: r.name,
            source: 'chess-results',
            url: '$crBase/tnr${r.tnr}.aspx?lan=1${r.snr != null ? '&art=9&snr=${r.snr}' : ''}',
            date: r.date,
            via: old?.via.isNotEmpty == true ? old!.via : via,
            snr: r.snr ?? old?.snr,
            games: old?.games ?? 0,
            pgn: old?.pgn ?? false,
            status: jr != null ? 'junk:$jr' : (old?.status ?? ''),
          );
        }

        for (final r in await cr.playerSearch(fideId: id)) {
          addTour(r, 'fide');
          if (r.playerName.isNotEmpty) aliases.add(r.playerName);
        }
        // muitos organizadores cadastram o jogador sem ID FIDE: procura também pelo nome
        if (last.isNotEmpty) {
          checkPause();
          tick(tr('FIDE: procurando "$name" no chess-results (torneios sem ID FIDE)…'));
          try {
            for (final r in await cr.playerSearch(last: last, first: first)) {
              if (found.containsKey('cr:${r.tnr}')) continue;
              if (r.ids.any((x) => x.length >= 7 && x != '$id')) continue; // é outra pessoa
              if (aliases.every((a) => personSim(a, r.playerName) < 0.99)) continue;
              addTour(r, 'nome');
            }
          } on Exception catch (e) {
            if (e is _Paused) rethrow;
          }
        }
        await persist();
        checkPause();

        // banco de partidas: tudo que estiver ligado ao ID FIDE, de uma vez
        tick(tr('FIDE: baixando do chess-results as partidas ligadas ao ID FIDE…'));
        final bulk = await cr.searchGames(fideId: id);
        if (bulk.isNotEmpty) {
          final byTour = <String, List<String>>{};
          for (final g in splitPgnGames(bulk)) {
            final t = _matchTour(found.values, pgnTags(g)['Event'] ?? '', pgnTags(g)['Date'] ?? '');
            (byTour[t?.key ?? ''] ??= []).add(g);
          }
          for (final e in byTour.entries) {
            checkPause();
            final n = await take(e.value.join('\n\n'), speed: await tourSpeed(cr, found[e.key]));
            final t = found[e.key];
            if (t != null) {
              count(e.key, n);
              t.pgn = true;
              if (n > 0) t.status = 'ok';
            }
          }
          await persist();
        }

        // ficha de cada torneio: cor e resultado oficiais e o link de cada partida
        final list = found.values.where((t) => t.source == 'chess-results' && !t.isJunk && fresh(t.key)).toList()
          ..sort((a, b) => b.date.compareTo(a.date));
        var i = 0;
        for (final t in list) {
          checkPause();
          i++;
          final tnr = t.key.substring(3);
          tick(tr('FIDE · chess-results: ${t.name} ($i de ${list.length})…'));
          try {
            final card = await cr.playerCard(tnr, snr: t.snr, name: aliases.isEmpty ? '' : nameParts(aliases.first).$3);
            final sp = await tourSpeed(cr, t);
            t.snr ??= card.snr;
            if (card.tournament.isNotEmpty) t.name = card.tournament;
            var n = 0;
            for (final r in card.rounds) {
              if (r.pgnId == null || r.opp.isEmpty || r.forfeit) continue;
              checkPause();
              final p = await cr.gamePage(r.pgnId!);
              if (p.moves.isEmpty) continue;
              n += await take(buildPgnFromPage(t.name, t.date, tnr, r, p, name), speed: sp);
            }
            // sem links na ficha: banco de partidas do torneio (por ID, depois pelo nome)
            if (n == 0 && (got[t.key] ?? 0) == 0 && t.games == 0 && !card.rounds.any((r) => r.pgnId != null)) {
              var pgn = await cr.searchGames(tnr: tnr, fideId: id);
              if (pgn.isEmpty && last.isNotEmpty) pgn = await cr.searchGames(tnr: tnr, last: last, first: first);
              if (pgn.isEmpty && last.isNotEmpty && first.isNotEmpty) pgn = await cr.searchGames(tnr: tnr, last: last);
              if (pgn.isNotEmpty) n += await take(pgn, speed: sp);
            }
            count(t.key, n);
            t.pgn = t.pgn || n > 0;
            t.status = t.games > 0 ? 'ok' : 'none';
          } on Exception catch (e) {
            if (e is _Paused) rethrow;
            t.status = 'error:${_msg(e)}';
            if (_msg(e).contains('limitou')) rethrow;
          }
          seen[t.key] = now;
          if (i % 3 == 0 || t.games > 0) await persist();
        }

        // partidas que já estavam no celular sem ritmo (ou com o clássico de vários
        // períodos lido como correspondência): corrige pelo ritmo do torneio
        final fix = (await db.gamesDeep(source.id!, light: true)).where((g) => g.speed.isEmpty || g.speed == 'Correspondência').toList();
        var fixed = 0;
        for (final g in fix) {
          var sp = g.speed == 'Correspondência' ? 'Clássico' : '';
          if (sp.isEmpty) {
            checkPause();
            sp = await tourSpeed(cr, _matchTour(found.values, g.event, g.date));
          }
          if (sp.isEmpty || sp == '-') continue;
          await db.setGameSpeed(g.id!, sp);
          fixed++;
        }
        if (fixed > 0) tick(tr('FIDE: ritmo corrigido em $fixed partida(s)'));
      } on Exception catch (e) {
        if (e is _Paused) rethrow;
        errors['chess-results'] = _msg(e);
      }
    }
    }

    // o Lichess atende uma requisição por vez: se a conta do Lichess deste oponente
    // estiver baixando agora, começa pelo chess-results em vez de esperar
    if (_lichessLock.busy) {
      await chessResultsPart();
      await lichessPart();
    } else {
      await lichessPart();
      await chessResultsPart();
    }
    await persist();

    // 3) transmissões escolhidas à mão (as que a busca não trouxe)
    final manual = otbTours(source).where((t) => !manualDone.contains('li:${t.id}')).toList();
    var i = 0;
    for (final t in manual) {
      checkPause();
      i++;
      tick(tr('FIDE: ${t.name} ($i de ${manual.length})…'));
      final pgn = await _lichessLock.run(() => broadcastPgn(t.id, c));
      await take(pgn);
    }
    await persist();
  }

  /// Torneio do chess-results ao qual uma partida do banco pertence (pelo nome do evento).
  static FoundTour? _matchTour(Iterable<FoundTour> tours, String event, String date) {
    Set<String> toks(String s) => normName(s).replaceAll(',', ' ').split(' ').where((x) => x.length > 1).toSet();
    final ev = toks(event);
    if (ev.isEmpty) return null;
    FoundTour? best;
    var bestScore = 0.0;
    for (final t in tours) {
      if (t.source != 'chess-results') continue;
      final tn = toks(t.name);
      if (tn.isEmpty) continue;
      var score = ev.intersection(tn).length / ev.union(tn).length;
      if (normName(t.name) == normName(event)) score += 1;
      final d = normalizeDate(date);
      if (d != null && t.date.isNotEmpty) {
        final dd = DateTime.tryParse(d)?.difference(DateTime.tryParse(t.date) ?? DateTime(0)).inDays.abs() ?? 999;
        if (dd < 20) {
          score += 0.3;
        } else if (dd > 400) {
          score -= 0.4;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        best = t;
      }
    }
    return bestScore >= 0.45 ? best : null;
  }

  /// Chess.com: arquivo mês a mês (o JSON informa se valeu rating).
  Future<void> _chesscom(
      http.Client c,
      int folderId,
      String user,
      PrepFilter filter,
      Future<List<_Parsed>> Function(List<(String, String)>) save,
      void Function(String) tick,
      void Function() checkPause) async {
    final u = user.toLowerCase();
    // identificador da conta: reconhece o jogador mesmo se ele trocou de nome
    String? uuid;
    try {
      final p = jsonDecode(await _get(c, Uri.https('api.chess.com', '/pub/player/$u')));
      if (p is Map) uuid = p['uuid'] as String?;
    } catch (_) {}
    final cursor = await _cursor(folderId, filter);
    final done = ((cursor['done'] as List?) ?? const []).map((e) => '$e').toSet();
    final list = jsonDecode(await _get(c, Uri.https('api.chess.com', '/pub/player/$u/games/archives')));
    final archives = ((list as Map)['archives'] as List? ?? const []).cast<String>();
    String month(String url) {
      final p = Uri.parse(url).pathSegments;
      return '${p[p.length - 2]}.${p.last}';
    }

    final fromM = filter.from.length >= 7 ? filter.from.substring(0, 7) : '';
    final toM = filter.to.length >= 7 ? filter.to.substring(0, 7) : '';
    final latest = archives.isEmpty ? '' : month(archives.last);
    final wanted = archives.where((a) {
      final m = month(a);
      // meses já baixados por completo são pulados (o mês atual sempre é revisto)
      if (done.contains(m) && m != latest) return false;
      return (fromM.isEmpty || m.compareTo(fromM) >= 0) && (toM.isEmpty || m.compareTo(toM) <= 0);
    }).toList();
    var i = 0;
    for (final url in wanted.reversed) {
      checkPause();
      i++;
      tick(tr('Chess.com ($user): mês ${month(url).replaceAll('.', '/')} ($i de ${wanted.length})…'));
      final data = jsonDecode(await _get(c, Uri.parse(url))) as Map;
      final items = <(String, String)>[];
      for (final g in (data['games'] as List? ?? const [])) {
        if (g is! Map || g['rules'] != 'chess' || g['pgn'] is! String) continue;
        var side = '';
        for (final color in ['white', 'black']) {
          final p = g[color];
          if (p is! Map) continue;
          if ('${p['username'] ?? ''}'.toLowerCase() == u || (uuid != null && p['uuid'] == uuid)) side = color;
        }
        var pgn = g['pgn'] as String;
        if (g['rated'] is bool) pgn = '[Rated "${g['rated']}"]\n$pgn';
        // sem o jogador identificado: marca com '?' para contar e descartar
        items.add((pgn, side.isEmpty ? '?' : side));
      }
      await save(items);
      done.add(month(url));
      cursor['done'] = done.toList()..sort();
      await _saveCursor(folderId, cursor);
    }
  }

  /// Lichess: recebe as partidas aos poucos (stream, da mais nova para a mais antiga),
  /// já filtradas pelo servidor. Guarda até onde chegou para retomar depois.
  Future<void> _lichess(
      http.Client c,
      int folderId,
      String user,
      PrepFilter filter,
      Future<List<_Parsed>> Function(List<(String, String)>) save,
      void Function(String) tick,
      void Function() checkPause) async {
    const perf = {
      'Bullet': 'bullet,ultraBullet',
      'Blitz': 'blitz',
      'Rápido': 'rapid',
      'Clássico': 'classical',
      'Correspondência': 'correspondence',
    };
    int? ms(String pgnDate, {bool end = false}) {
      final d = parsePgnDate(pgnDate);
      if (d == null) return null;
      return (end ? d.add(const Duration(days: 1)) : d).millisecondsSinceEpoch;
    }

    final base = <String, String>{
      'clocks': 'true',
      'evals': 'false',
      'opening': 'true',
      if (filter.speeds.isNotEmpty) 'perfType': filter.speeds.map((s) => perf[s]).whereType<String>().join(','),
      if (filter.rated == 'yes') 'rated': 'true',
      if (filter.rated == 'no') 'rated': 'false',
      if (filter.color.isNotEmpty) 'color': filter.color,
    };
    final since = ms(filter.from);
    final until = ms(filter.to, end: true);
    final cursor = await _cursor(folderId, filter);
    final newest = cursor['newest'] as int?;
    final oldest = cursor['oldest'] as int?;
    final complete = cursor['complete'] == true;

    // 1) partidas novas desde o último download (só confirma no fim)
    if (newest != null) {
      var top = newest;
      await _lichessStream(c, user, {
        ...base,
        'since': '${math.max(since ?? 0, newest + 1)}',
        if (until != null) 'until': '$until',
      }, (texts) async {
        for (final (_, _, t) in await save(texts)) {
          if (t != null && t > top) top = t;
        }
      }, tick, checkPause, 'novas');
      cursor['newest'] = top;
      await _saveCursor(folderId, cursor);
    }

    // 2) continua para trás de onde parou (ou baixa tudo, na primeira vez)
    if (!complete) {
      await _lichessStream(c, user, {
        ...base,
        if (since != null) 'since': '$since',
        if (oldest != null) 'until': '${oldest - 1}' else if (until != null) 'until': '$until',
      }, (texts) async {
        for (final (_, _, t) in await save(texts)) {
          if (t == null) continue;
          if (cursor['newest'] == null || t > (cursor['newest'] as int)) cursor['newest'] = t;
          if (cursor['oldest'] == null || t < (cursor['oldest'] as int)) cursor['oldest'] = t;
        }
        await _saveCursor(folderId, cursor);
      }, tick, checkPause, oldest != null ? 'continuando' : 'histórico');
      cursor['complete'] = true;
      await _saveCursor(folderId, cursor);
    }
  }

  /// Lê o stream em lotes de até 100 partidas; cada lote é convertido fora da tela.
  Future<void> _lichessStream(
      http.Client c,
      String user,
      Map<String, String> params,
      Future<void> Function(List<(String, String)>) onBatch,
      void Function(String) tick,
      void Function() checkPause,
      String label) async {
    tick(tr('Lichess ($user): conectando ($label)…'));
    final req = http.Request('GET', Uri.https('lichess.org', '/api/games/user/$user', params))
      ..headers['User-Agent'] = _ua
      ..headers['Accept'] = 'application/x-chess-pgn';
    final res = await c.send(req).timeout(const Duration(seconds: 60));
    if (res.statusCode == 404) throw Exception('usuário não encontrado');
    if (res.statusCode == 429) throw Exception('muitas requisições, tente daqui a pouco');
    if (res.statusCode != 200) throw Exception('erro ${res.statusCode}');
    var buffer = '';
    var pending = <(String, String)>[];
    final splitter = RegExp(r'\n\s*\n(?=\[Event )');
    await for (final chunk in res.stream.transform(const Utf8Decoder(allowMalformed: true))) {
      checkPause();
      buffer += chunk.replaceAll('\r\n', '\n');
      if (!buffer.contains('[Event ', 1)) continue;
      final parts = buffer.split(splitter);
      buffer = parts.removeLast(); // a última pode estar incompleta
      pending.addAll(parts.map((t) => (t, '')));
      if (pending.length >= 100) {
        final batch = pending;
        pending = [];
        await onBatch(batch);
      }
    }
    pending.addAll(splitPgnGames(buffer).map((t) => (t, '')));
    await onBatch(pending);
  }
}
