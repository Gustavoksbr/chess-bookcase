import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Busca automática de partidas presenciais de um jogador FIDE.
///
/// Porte para Dart do proxy do FIDE Tree (github.com/Gustavoksbr/fide-tree,
/// proxy/worker.js), rodando no próprio celular:
/// - chess-results: busca de jogador (SpielerSuche) por ID FIDE e por nome, banco
///   de partidas (PartieSuche) com "Download as PGN-File", ficha do jogador
///   (art=9) com cor/resultado oficiais e o link de cada partida (art=36);
/// - Lichess: transmissões em que ele jogou (página /fide/{id}; se a Cloudflare
///   barrar, a busca de transmissões pelo sobrenome) e o endpoint de jogador de
///   cada torneio, que confirma e lista as partidas.
///
/// Uma requisição por vez, com pausa; o que já foi conferido fica guardado.

const _ua = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36';
const crBase = 'https://chess-results.com';

class FoundTour {
  FoundTour({
    required this.key,
    required this.name,
    required this.source,
    required this.url,
    this.games = 0,
    this.pgn = false,
    this.date = '',
    this.via = '',
    this.status = '',
    this.snr,
    this.speed = '',
  });

  /// Ritmo do torneio (da página do chess-results): 'Clássico', 'Rápido', 'Blitz';
  /// '-' = já conferido e a página não diz; '' = ainda não conferido.
  String speed;

  /// 'li:<slug do torneio>' ou 'cr:<tnr>'
  final String key;
  String name;
  final String source; // 'lichess' | 'chess-results'
  String url;
  int games;
  bool pgn;
  String date; // aaaa-mm-dd
  String via; // 'fide' | 'nome' | 'busca'
  /// '' (a conferir) | 'ok' | 'none' | 'junk:<motivo>' | 'online' | 'error:<msg>'
  String status;
  String? snr;

  bool get isJunk => status.startsWith('junk');
  bool get isOnline => status == 'online';

  Map<String, dynamic> toJson() => {
        'key': key,
        'name': name,
        'source': source,
        'url': url,
        'games': games,
        'pgn': pgn,
        'date': date,
        'via': via,
        'status': status,
        'speed': speed,
        if (snr != null) 'snr': snr,
      };

  factory FoundTour.fromJson(Map j) => FoundTour(
        key: '${j['key']}',
        name: '${j['name']}',
        source: '${j['source']}',
        url: '${j['url'] ?? ''}',
        games: (j['games'] as num?)?.toInt() ?? 0,
        pgn: j['pgn'] == true,
        date: '${j['date'] ?? ''}',
        via: '${j['via'] ?? ''}',
        status: '${j['status'] ?? ''}',
        speed: '${j['speed'] ?? ''}',
        snr: j['snr'] as String?,
      );
}

// ------------------------------------------------------------------ texto

const _cp1252 = {
  0x80: 0x20ac, 0x82: 0x201a, 0x83: 0x0192, 0x84: 0x201e, 0x85: 0x2026, 0x86: 0x2020, //
  0x87: 0x2021, 0x88: 0x02c6, 0x89: 0x2030, 0x8a: 0x0160, 0x8b: 0x2039, 0x8c: 0x0152,
  0x8e: 0x017d, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201c, 0x94: 0x201d, 0x95: 0x2022,
  0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02dc, 0x99: 0x2122, 0x9a: 0x0161, 0x9b: 0x203a,
  0x9c: 0x0153, 0x9e: 0x017e, 0x9f: 0x0178,
};

/// UTF-8; se não for, Windows-1252 (o chess-results manda o PGN assim).
String decodeBytes(List<int> bytes) {
  try {
    return utf8.decode(bytes).replaceFirst('\uFEFF', '');
  } catch (_) {
    return String.fromCharCodes(bytes.map((b) => _cp1252[b] ?? b));
  }
}

String decodeEntities(String s) => s
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&quot;', '"')
    .replaceAll(RegExp('&#39;|&apos;'), "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&frac12;', '½')
    .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)))
    .replaceAllMapped(RegExp(r'&#x([0-9a-f]+);', caseSensitive: false), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
    .replaceAll('&amp;', '&');

String stripTags(String html) => decodeEntities(html.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ').replaceAll(RegExp(r'<[^>]+>'), ' '))
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String? _attr(String tag, String name) {
  final m = RegExp('\\b$name\\s*=\\s*("([^"]*)"|\'([^\']*)\'|([^\\s>]+))', caseSensitive: false).firstMatch(tag);
  if (m == null) return null;
  return decodeEntities(m.group(2) ?? m.group(3) ?? m.group(4) ?? '');
}

/// Tira o PGN de uma resposta (pode vir puro ou dentro de uma página).
String? extractPgn(String body) {
  final i = body.indexOf('[Event ');
  final j = body.indexOf('[Event &quot;');
  final k = i < 0 ? j : (j < 0 ? i : (i < j ? i : j));
  if (k < 0) return null;
  var s = body.substring(k);
  if (s.contains('<')) {
    final end = RegExp(r'</(textarea|pre|div|body)', caseSensitive: false).firstMatch(s);
    if (end != null) s = s.substring(0, end.start);
    s = decodeEntities(s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'<[^>]+>'), ''));
  } else {
    s = decodeEntities(s);
  }
  return s.trim().isEmpty ? null : s;
}

// -------------------------------------------------------------- sessão HTTP

class _Redirect implements Exception {
  _Redirect(this.to);
  final Uri to;
}

class _Resp {
  _Resp(this.status, this.url, this.text);
  final int status;
  final Uri url;
  final String text;
}

/// Cookies + redirecionamentos à mão (o chess-results manda para s1/s2/s3) + pausa
/// entre requisições, para não pesar no site.
class WebSession {
  WebSession(this.c, {this.pause = const Duration(milliseconds: 600)});
  final http.Client c;
  final Duration pause;
  final _cookies = <String, String>{};
  static DateTime _last = DateTime(2000);

  Future<void> _wait() async {
    final d = pause - DateTime.now().difference(_last);
    if (d > Duration.zero) await Future<void>.delayed(d);
    _last = DateTime.now();
  }

  void _store(http.BaseResponse r) {
    final raw = r.headers['set-cookie'];
    if (raw == null) return;
    for (final c in raw.split(RegExp(r',(?=\s*[A-Za-z0-9_.\-]+=)'))) {
      final kv = c.split(';').first;
      final i = kv.indexOf('=');
      if (i > 0) _cookies[kv.substring(0, i).trim()] = kv.substring(i + 1).trim();
    }
  }

  Future<_Resp> fetch(Uri url,
      {String method = 'GET', Map<String, String>? form, Map<String, String>? headers, bool noFollow = false, int hops = 0}) async {
    await _wait();
    final req = http.Request(method, url)
      ..followRedirects = false
      ..headers.addAll({
        'User-Agent': _ua,
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'en-US,en;q=0.8',
        if (_cookies.isNotEmpty) 'Cookie': _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
        ...?headers,
      });
    if (form != null) req.bodyFields = form;
    final res = await c.send(req).timeout(const Duration(seconds: 60));
    _store(res);
    final bytes = await res.stream.toBytes();
    if (const [301, 302, 303, 307, 308].contains(res.statusCode)) {
      final loc = res.headers['location'];
      if (loc != null) {
        final next = url.resolve(loc);
        if (noFollow) throw _Redirect(next);
        if (hops < 8) {
          final keep = res.statusCode == 307 || res.statusCode == 308;
          return fetch(next, method: keep ? method : 'GET', form: keep ? form : null, headers: headers, hops: hops + 1);
        }
      }
    }
    return _Resp(res.statusCode, url, decodeBytes(bytes));
  }
}

// ------------------------------------------------------------ formulários

class _Form {
  _Form(this.action, this.fields, this.selects, this.names);
  final Uri action;
  final Map<String, String> fields;
  final Map<String, List<(String, String)>> selects; // (valor, rótulo)
  final List<String> names;

  String? find(RegExp re) {
    for (final n in names) {
      if (re.hasMatch(n)) return n;
    }
    return null;
  }

  /// Opção "linhas por página" com o maior número.
  (String, String)? maxRows() {
    for (final e in selects.entries) {
      if (!RegExp('anzahl_zeilen', caseSensitive: false).hasMatch(e.key)) continue;
      (int, String)? best;
      for (final (value, label) in e.value) {
        final n = int.tryParse(label.replaceAll(RegExp(r'\D'), ''));
        if (n != null && (best == null || n > best.$1)) best = (n, value);
      }
      if (best != null) return (e.key, best.$2);
    }
    return null;
  }
}

_Form _parseForm(String html, Uri pageUrl) {
  final formTag = RegExp(r'<form\b[^>]*>', caseSensitive: false).firstMatch(html)?.group(0) ?? '';
  final action = _attr(formTag, 'action');
  final fields = <String, String>{};
  final names = <String>[];
  for (final m in RegExp(r'<input\b[^>]*>', caseSensitive: false).allMatches(html)) {
    final tag = m.group(0)!;
    final name = _attr(tag, 'name');
    if (name == null) continue;
    names.add(name);
    final type = (_attr(tag, 'type') ?? 'text').toLowerCase();
    if (type == 'submit' || type == 'button' || type == 'image') continue;
    if (type == 'checkbox' || type == 'radio') {
      if (RegExp(r'\bchecked\b', caseSensitive: false).hasMatch(tag)) fields[name] = _attr(tag, 'value') ?? 'on';
      continue;
    }
    fields[name] = _attr(tag, 'value') ?? '';
  }
  final selects = <String, List<(String, String)>>{};
  for (final m in RegExp(r'<select\b([^>]*)>([\s\S]*?)</select>', caseSensitive: false).allMatches(html)) {
    final name = _attr('<x ${m.group(1)}>', 'name');
    if (name == null) continue;
    names.add(name);
    final opts = <(String, String)>[];
    String? sel;
    for (final o in RegExp(r'<option\b([^>]*)>([\s\S]*?)</option>', caseSensitive: false).allMatches(m.group(2)!)) {
      final label = stripTags(o.group(2)!);
      final value = _attr('<x ${o.group(1)}>', 'value') ?? label;
      opts.add((value, label));
      if (RegExp(r'\bselected\b', caseSensitive: false).hasMatch(o.group(1)!)) sel = value;
    }
    selects[name] = opts;
    if (opts.isNotEmpty) fields[name] = sel ?? opts.first.$1;
  }
  return _Form(action == null || action.isEmpty ? pageUrl : pageUrl.resolve(action), fields, selects, names);
}

Future<_Resp> _postForm(WebSession s, _Form form, Map<String, String> fields, Uri referer) => s.fetch(form.action,
    method: 'POST',
    form: fields,
    noFollow: true,
    headers: {'Origin': '${form.action.scheme}://${form.action.host}', 'Referer': '$referer'});

/// GET do formulário → POST; se o balanceador mandar o POST para outro servidor, recomeça lá.
Future<T> _withNodeRetry<T>(Uri start, Future<T> Function(Uri) fn) async {
  var url = start;
  for (var i = 0; i < 4; i++) {
    try {
      return await fn(url);
    } on _Redirect catch (r) {
      url = r.to;
    }
  }
  throw Exception('o chess-results ficou redirecionando entre servidores; tente de novo');
}

bool _looksLikeHtml(String t) {
  final head = t.length > 2000 ? t.substring(0, 2000) : t;
  return RegExp(r'^\s*<').hasMatch(t) || RegExp(r'<html[\s>]', caseSensitive: false).hasMatch(head);
}

void _checkBlock(_Resp r) {
  final head = r.text.length > 5000 ? r.text.substring(0, 5000) : r.text;
  if (r.status == 429 || RegExp('too many requests|access denied|captcha', caseSensitive: false).hasMatch(head)) {
    throw Exception('o chess-results limitou as requisições; tente mais tarde');
  }
}

// --------------------------------------------------------------- tabelas

class HtmlRow {
  HtmlRow(this.raw, this.th, this.rawCells) : cells = rawCells.map(stripTags).toList();
  final String raw;
  final bool th;
  final List<String> rawCells;
  final List<String> cells;
}

class _RowB {
  _RowB(this.start);
  final int start;
  String raw = '';
  bool th = false;
  final cells = <String>[];
}

class _Frame {
  _Frame(this.type, {this.table, this.row, this.start = 0, this.tr, this.th = false});
  final String type;
  final List<_RowB>? table;
  final _RowB? row;
  final int start;
  final _RowB? tr;
  final bool th;
}

/// Tabelas HTML respeitando tabelas aninhadas (a ficha do chess-results tem).
List<List<HtmlRow>> parseTables(String html) {
  final tables = <List<_RowB>>[];
  final stack = <_Frame>[];
  _Frame? up(String type) {
    for (var i = stack.length - 1; i >= 0; i--) {
      if (stack[i].type == type) return stack[i];
    }
    return null;
  }

  for (final m in RegExp(r'<(/?)(table|tr|td|th)\b[^>]*>', caseSensitive: false).allMatches(html)) {
    final close = m.group(1) == '/';
    final tag = m.group(2)!.toLowerCase();
    if (!close) {
      if (tag == 'table') {
        final t = <_RowB>[];
        tables.add(t);
        stack.add(_Frame('table', table: t));
      } else if (tag == 'tr') {
        final row = _RowB(m.end);
        up('table')?.table!.add(row);
        stack.add(_Frame('tr', row: row));
      } else {
        stack.add(_Frame('td', start: m.end, tr: up('tr')?.row, th: tag == 'th'));
      }
    } else {
      final want = tag == 'th' ? 'td' : tag;
      var i = stack.length - 1;
      while (i >= 0 && stack[i].type != want) {
        i--;
      }
      if (i < 0) continue;
      final it = stack[i];
      stack.removeRange(i, stack.length);
      if (want == 'td' && it.tr != null) {
        it.tr!.cells.add(html.substring(it.start, m.start));
        if (it.th) it.tr!.th = true;
      } else if (want == 'tr') {
        it.row!.raw = html.substring(it.row!.start, m.start);
      }
    }
  }
  return [
    for (final t in tables) [for (final r in t) HtmlRow(r.raw, r.th, r.cells)]
  ];
}

String? normalizeDate(String? s) {
  if (s == null) return null;
  var m = RegExp(r'(\d{4})[/.\-](\d{1,2})[/.\-](\d{1,2})').firstMatch(s);
  if (m != null) return '${m.group(1)}-${m.group(2)!.padLeft(2, '0')}-${m.group(3)!.padLeft(2, '0')}';
  m = RegExp(r'(\d{1,2})[/.](\d{1,2})[/.](\d{4})').firstMatch(s);
  if (m != null) return '${m.group(3)}-${m.group(2)!.padLeft(2, '0')}-${m.group(1)!.padLeft(2, '0')}';
  return null;
}

// ------------------------------------------------------------- nomes

String normName(String s) {
  const from = 'áàâãäåéèêëíìîïóòôõöøúùûüçñýćčšžłńśźżőűÁÀÂÃÄÅÉÈÊËÍÌÎÏÓÒÔÕÖØÚÙÛÜÇÑÝĆČŠŽŁŃŚŹŻŐŰ';
  const to = 'aaaaaaeeeeiiiioooooouuuucnyccszlnszzouAAAAAAEEEEIIIIOOOOOOUUUUCNYCCSZLNSZZOU';
  final b = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b
      .toString()
      .toLowerCase()
      .replaceAll(RegExp(r'\b(gm|im|fm|cm|wgm|wim|wfm|wcm|nm|cnm|mn|mf|agm)\b'), ' ')
      .replaceAll(RegExp(r'[^a-z,]+'), ' ')
      .replaceAll(RegExp(r'\s*,\s*'), ',')
      .trim();
}

/// Semelhança entre dois nomes de pessoa (0–1), pelas palavras em comum.
double personSim(String a, String b) {
  List<String> toks(String s) => normName(s).replaceAll(',', ' ').split(' ').where((x) => x.length > 1).toList();
  final A = toks(a).toSet();
  final B = toks(b);
  if (A.isEmpty || B.isEmpty) return 0;
  final hit = B.where(A.contains).length;
  return hit / (A.length > B.length ? A.length : B.length);
}

/// "Nakamura, Hikaru" → (sobrenome, primeiro nome, "Hikaru Nakamura")
(String, String, String) nameParts(String src) {
  src = src.trim();
  if (src.isEmpty) return ('', '', '');
  if (src.contains(',')) {
    final p = src.split(',').map((e) => e.trim()).toList();
    final first = p.length > 1 && p[1].isNotEmpty ? p[1].split(RegExp(r'\s+')).first : '';
    return (p[0], first, '$first ${p[0]}'.trim());
  }
  final parts = src.split(RegExp(r'\s+'));
  return (parts.last, parts.length > 1 ? parts.first : '', src);
}

final _tagRe = RegExp(r'^\[(\w+)\s+"((?:[^"\\]|\\.)*)"\]', multiLine: true);
Map<String, String> pgnTags(String pgn) => {for (final m in _tagRe.allMatches(pgn)) m.group(1)!: m.group(2)!};

/// 960, Freestyle, posição montada: estragariam a árvore.
bool isOddVariant(String pgn) {
  final h = pgnTags(pgn);
  final v = h['Variant'];
  return (v != null && !RegExp(r'^(standard|chess|from position)?$', caseSensitive: false).hasMatch(v)) || h['SetUp'] == '1' || h['FEN'] != null;
}

/// Partida online que veio numa transmissão (Titled Tuesday, CCT…).
bool isOnlineGame(String pgn) {
  final h = pgnTags(pgn);
  return onlineSiteRe.hasMatch(h['Site'] ?? '') || RegExp(r'^CCT_', caseSensitive: false).hasMatch(h['Event'] ?? '');
}

/// Chave entre fontes (chess-results × Lichess): nomes + 30 primeiros lances.
String crossKey(String pgn) {
  final h = pgnTags(pgn);
  // "Nakamura, Hikaru" e "Hikaru Nakamura" dão a mesma chave
  String person(String n) => (normName(n).replaceAll(',', ' ').split(' ').where((t) => t.length > 1).toList()..sort()).join('_');

  final body = pgn.replaceAll(_tagRe, ' ');
  final moves = body
      .replaceAll(RegExp(r'\{[^}]*\}'), ' ')
      .replaceAll(RegExp(r'\([^()]*\)'), ' ')
      .replaceAll(RegExp(r'\$\d+'), ' ')
      .replaceAll(RegExp(r'\d+\.(\.\.)?'), ' ')
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty && !RegExp(r'^(1-0|0-1|1/2-1/2|\*)$').hasMatch(t))
      .map((t) => t.replaceAll(RegExp(r'[+#!?]'), ''))
      .take(30)
      .toList();
  final date = moves.length >= 16 ? '' : (h['Date'] ?? '').padRight(4).substring(0, 4);
  return '$date|${person(h['White'] ?? '')}~${person(h['Black'] ?? '')}|${moves.join()}';
}

// ------------------------------------------------------ torneios estranhos

final onlineRe = RegExp(
    r'titled[- ]tuesday|online|esports|e-sports|chess[- .]?com|speed[- ]?chess|bullet|freestyle|chess[- ]?960|fischer[- ]random|bughouse|global[- ]chess[- ]league|champions[- ]chess[- ]tour|training[- ]match|\bcct\b|division[- ]\d|airthings|chessable[- ]masters|chesskid[- ]cup|meltwater|julius[- ]baer|aimchess|opera[- ]euro|magnus[- ]carlsen[- ]invitational|play-?in',
    caseSensitive: false);
final onlineSiteRe = RegExp(r'chess\.com|lichess\.org|chess24|internet|online|^-$', caseSensitive: false);

/// Torneios de teste de árbitros/organizadores usam IDs de jogadores famosos.
String? junkReason(String name, String date) {
  if (RegExp(
          r'\b(test\w*|prueba\w*|teste\w*|seminar\w*|semin[aá]rio|demo|curso|course|exemplo|example|ejemplo|probe|workshop|ensayo|examen|exame|exam|practica|pr[aá]ctica|simulacro|ejercicio|exercise)\b|_test|test_',
          caseSensitive: false)
      .hasMatch(name)) {
    return 'torneio de teste';
  }
  final y = int.tryParse(date.length >= 4 ? date.substring(0, 4) : '');
  if (y != null && y < 1990) return 'data impossível';
  final today = DateTime.now().toIso8601String().substring(0, 10);
  if (date.isNotEmpty && date.compareTo(today) > 0) return 'ainda não aconteceu';
  return null;
}

// ----------------------------------------------------------- chess-results

class CrPlayerRow {
  CrPlayerRow(this.tnr, this.snr, this.name, this.playerName, this.date, this.ids);
  final String tnr;
  final String? snr;
  final String name; // torneio
  final String playerName;
  final String date;
  final List<String> ids;
}

/// Linhas da busca de jogador: Name | ID | FideID | … | Tournament | End-Date.
List<CrPlayerRow> parsePlayerRows(String html) {
  final out = <CrPlayerRow>[];
  final seen = <String>{};
  final reName = RegExp(r'^name$', caseSensitive: false);
  final reTour = RegExp(r'^(tournament|turnier|torneio)$', caseSensitive: false);
  for (final rows in parseTables(html)) {
    final hIdx = rows.indexWhere((r) => r.cells.any(reName.hasMatch) && r.cells.any(reTour.hasMatch));
    if (hIdx < 0) continue;
    final h = rows[hIdx].cells;
    int col(RegExp re) => h.indexWhere(re.hasMatch);
    final iName = col(reName);
    final iT = col(reTour);
    final iDate = col(RegExp(r'end-?date|ende|data', caseSensitive: false));
    final iId = col(RegExp(r'^ID$'));
    final iFide = col(RegExp(r'^fide-?id$', caseSensitive: false));
    for (var k = hIdx + 1; k < rows.length; k++) {
      final r = rows[k];
      if (r.cells.length != h.length) continue;
      final tLink = RegExp(r'tnr(\d+)\.aspx', caseSensitive: false).firstMatch(r.rawCells[iT]) ??
          RegExp(r'tnr(\d+)\.aspx', caseSensitive: false).firstMatch(r.raw);
      if (tLink == null) continue;
      final tnr = tLink.group(1)!;
      final href = RegExp(r'''href\s*=\s*["']([^"']*)["']''', caseSensitive: false).firstMatch(r.rawCells[iName])?.group(1);
      final snr = href == null ? null : RegExp(r'[?&]snr=(\d+)', caseSensitive: false).firstMatch(decodeEntities(href))?.group(1);
      if (!seen.add('$tnr:${snr ?? r.cells[iName]}')) continue;
      final dateCell = iDate >= 0 ? r.cells[iDate] : r.cells.firstWhere((c) => RegExp(r'\d{4}/\d{2}/\d{2}').hasMatch(c), orElse: () => '');
      out.add(CrPlayerRow(
        tnr,
        snr,
        r.cells[iT],
        r.cells[iName],
        normalizeDate(dateCell) ?? '',
        [if (iId >= 0) r.cells[iId], if (iFide >= 0) r.cells[iFide]].where((x) => RegExp(r'^\d{4,10}$').hasMatch(x)).toList(),
      ));
    }
    if (out.isNotEmpty) break;
  }
  return out;
}

class CrRound {
  CrRound(this.rd, this.board, this.opp, this.oppElo, this.res, this.forfeit, this.color, this.pgnId);
  final int rd;
  final String board;
  final String opp;
  final int? oppElo;
  final double? res;
  final bool forfeit;
  final String? color; // 'white' | 'black'
  final String? pgnId;
}

class CrCard {
  CrCard(this.tournament, this.snr, this.rounds);
  final String tournament;
  final String? snr;
  final List<CrRound> rounds;
}

class CrGamePage {
  CrGamePage(this.id, this.white, this.black, this.whiteElo, this.blackElo, this.date, this.moves);
  final String id;
  final String? white, black;
  final int? whiteElo, blackElo;
  final String? date;
  final String moves;
}

/// (resultado, por W.O.)
(double, bool)? parseRes(String t) {
  final x = t.replaceAll(RegExp(r'\s'), '').replaceAll('0,5', '½').replaceAll('1/2', '½');
  if (RegExp(r'^1K?$|^\+$').hasMatch(x)) return (1.0, x == '+' || x.endsWith('K'));
  if (RegExp(r'^0K?$|^-$').hasMatch(x)) return (0.0, x == '-' || x.endsWith('K'));
  if (RegExp(r'^½K?$|^=$').hasMatch(x)) return (0.5, false);
  return null;
}

class ChessResults {
  ChessResults(this.c);
  final http.Client c;

  /// Busca de jogador: torneios em que aparece (por ID FIDE ou por nome).
  Future<List<CrPlayerRow>> playerSearch({int? fideId, String last = '', String first = ''}) =>
      _withNodeRetry(Uri.parse('$crBase/SpielerSuche.aspx?lan=1'), (url) async {
        final s = WebSession(c);
        final page = await s.fetch(url);
        _checkBlock(page);
        final form = _parseForm(page.text, page.url);
        final f = {...form.fields, '__EVENTTARGET': '', '__EVENTARGUMENT': '', '__LASTFOCUS': ''};
        void set(RegExp re, String fallback, String v) => f[form.find(re) ?? fallback] = v;
        set(RegExp(r'fide.?id', caseSensitive: false), r'ctl00$P1$txt_fideID', fideId == null ? '' : '$fideId');
        set(RegExp('txt_nachname', caseSensitive: false), r'ctl00$P1$txt_nachname', last);
        set(RegExp('txt_vorname', caseSensitive: false), r'ctl00$P1$txt_vorname', first);
        final rows = form.maxRows();
        if (rows != null) f[rows.$1] = rows.$2;
        f[form.find(RegExp(r'cb_suchen$', caseSensitive: false)) ?? r'ctl00$P1$cb_suchen'] = 'Search';
        final res = await _postForm(s, form, f, page.url);
        _checkBlock(res);
        return parsePlayerRows(res.text);
      });

  /// Banco de partidas: busca (por ID FIDE, nome e/ou torneio) e "Download as PGN-File".
  Future<String> searchGames({int? fideId, String? tnr, String last = '', String first = ''}) =>
      _withNodeRetry(Uri.parse('$crBase/PartieSuche.aspx?lan=1'), (url) async {
        final s = WebSession(c);
        final page = await s.fetch(url);
        _checkBlock(page);
        final form = _parseForm(page.text, page.url);
        final f = {...form.fields, '__EVENTTARGET': '', '__EVENTARGUMENT': '', '__LASTFOCUS': ''};
        void set(RegExp re, String fallback, String v) => f[form.find(re) ?? fallback] = v;
        set(RegExp(r'fide.?id', caseSensitive: false), r'ctl00$P1$Txt_FideID', fideId == null ? '' : '$fideId');
        set(RegExp('txt_nachname', caseSensitive: false), r'ctl00$P1$txt_nachname', last);
        set(RegExp('txt_vorname', caseSensitive: false), r'ctl00$P1$txt_vorname', first);
        set(RegExp('txt_dbkey', caseSensitive: false), r'ctl00$P1$txt_dbkey', tnr ?? '');
        final rows = form.maxRows();
        if (rows != null) f[rows.$1] = rows.$2;
        final searchBtn = form.find(RegExp('SuchenPartie', caseSensitive: false)) ?? r'ctl00$P1$cb_SuchenPartie';
        final r1 = await _postForm(s, form, {...f, searchBtn: 'Search'}, page.url);
        _checkBlock(r1);
        if (!RegExp('DownLoadPGN', caseSensitive: false).hasMatch(r1.text)) return '';
        final form2 = _parseForm(r1.text, r1.url);
        final f2 = {...f};
        for (final k in ['__VIEWSTATE', '__VIEWSTATEGENERATOR', '__EVENTVALIDATION']) {
          if (form2.fields[k] != null) f2[k] = form2.fields[k]!;
        }
        f2[form2.find(RegExp('DownLoadPGN', caseSensitive: false)) ?? r'ctl00$P1$cb_DownLoadPGN'] = 'Download as PGN-File';
        final r2 = await _postForm(s, form2, f2, r1.url);
        if (_looksLikeHtml(r2.text)) return '';
        return r2.text.trim();
      });

  /// Torneios antigos escondem os links ("shown after clicking the following button"): aperta o botão.
  Future<_Resp> _withLinks(WebSession s, Uri url, [int depth = 0]) async {
    final page = await s.fetch(url);
    _checkBlock(page);
    if (!RegExp(r'after clicking the following button|nach Klick auf folgenden Button|ap[oó]s clicar no bot[aã]o|despu[eé]s de hacer clic',
            caseSensitive: false)
        .hasMatch(page.text)) {
      return page;
    }
    final form = _parseForm(page.text, page.url);
    final submits = [
      for (final m in RegExp(r'''<input\b[^>]*type\s*=\s*["']?submit["']?[^>]*>''', caseSensitive: false).allMatches(page.text))
        (_attr(m.group(0)!, 'name'), _attr(m.group(0)!, 'value') ?? '')
    ];
    (String?, String)? btn;
    for (final b in submits) {
      if (b.$1 != null && RegExp('alle|detail|link|show', caseSensitive: false).hasMatch(b.$1!)) btn ??= b;
    }
    for (final b in submits) {
      if (b.$1 != null && RegExp('show|exibir|mostrar|anzeigen|details|links', caseSensitive: false).hasMatch(b.$2)) btn ??= b;
    }
    if (btn == null) return page;
    try {
      return await _postForm(s, form, {...form.fields, '__EVENTTARGET': '', '__EVENTARGUMENT': '', btn.$1!: btn.$2}, page.url);
    } on _Redirect catch (r) {
      if (depth > 2) rethrow;
      return _withLinks(s, r.to, depth + 1);
    }
  }

  /// Ficha do jogador no torneio: rodadas com adversário, cor, resultado oficial e id da partida.
  Future<CrCard> playerCard(String tnr, {String? snr, String name = ''}) async {
    final s = WebSession(c);
    if (snr == null) {
      if (name.isEmpty) return CrCard('', null, const []);
      snr = await _findSnr(s, tnr, name);
      if (snr == null) return CrCard('', null, const []);
    }
    final page = await _withLinks(s, Uri.parse('$crBase/tnr$tnr.aspx?lan=1&art=9&snr=$snr'));
    final html = page.text;
    final rounds = <CrRound>[];
    final reRd = RegExp(r'^Rd\.?$', caseSensitive: false), reRes = RegExp(r'^Res\.?$', caseSensitive: false);
    for (final rows in parseTables(html)) {
      final hIdx = rows.indexWhere((r) => r.th && r.cells.any(reRd.hasMatch) && r.cells.any(reRes.hasMatch));
      if (hIdx < 0) continue;
      final h = rows[hIdx].cells;
      int col(RegExp re) => h.indexWhere(re.hasMatch);
      final iRd = col(reRd), iRes = col(reRes);
      final iBo = col(RegExp(r'^Bo\.?$', caseSensitive: false));
      final iName = col(RegExp(r'^Name$', caseSensitive: false));
      final iRtg = col(RegExp(r'^Rtg(I)?$|^Elo(I)?$|^FideElo$', caseSensitive: false));
      for (var k = hIdx + 1; k < rows.length; k++) {
        final r = rows[k];
        if (r.th) break;
        final c = r.cells;
        if (c.isEmpty || !RegExp(r'^\d+$').hasMatch(c[0])) continue;
        final off = c.length - h.length;
        String pick(int i, bool right) {
          final j = right ? i + off : i;
          return i < 0 || j < 0 || j >= c.length ? '' : c[j];
        }

        // o resultado fica na célula com a caixinha de cor (tabela aninhada)
        (double, bool)? res;
        final fi = r.rawCells.indexWhere((x) => RegExp(r'Farbe|<table', caseSensitive: false).hasMatch(x));
        if (fi >= 0) res = parseRes(c[fi]);
        res ??= parseRes(pick(iRes, false));
        res ??= parseRes(pick(iRes, true));
        final color = RegExp(r'''Farbe\s*w|FarbewT|class=["'][^"']*\bwhite''', caseSensitive: false).hasMatch(r.raw)
            ? 'white'
            : RegExp(r'''Farbe\s*s|FarbesT|class=["'][^"']*\bblack''', caseSensitive: false).hasMatch(r.raw)
                ? 'black'
                : null;
        final pgnId = (RegExp(r'art=36(?:&|&amp;)id=(\d+)', caseSensitive: false).firstMatch(r.raw) ??
                RegExp(r'id=(\d+)(?:&|&amp;)art=36', caseSensitive: false).firstMatch(r.raw))
            ?.group(1);
        rounds.add(CrRound(int.tryParse(c[iRd >= 0 ? iRd : 0]) ?? 0, iBo >= 0 ? pick(iBo, false) : '', pick(iName, false),
            int.tryParse(pick(iRtg, false)), res?.$1, res?.$2 ?? false, color, pgnId));
      }
      if (rounds.isNotEmpty) break;
    }
    final title = RegExp(r'<h2[^>]*>([\s\S]*?)</h2>', caseSensitive: false).firstMatch(html)?.group(1);
    return CrCard(title == null ? '' : stripTags(title), snr, rounds);
  }

  Future<String?> _findSnr(WebSession s, String tnr, String name) async {
    final page = await _withLinks(s, Uri.parse('$crBase/tnr$tnr.aspx?lan=1&art=0'));
    final rows = parseTables(page.text).expand((t) => t).toList();
    final reName = RegExp(r'^name$', caseSensitive: false);
    final header = rows.where((r) => r.th && r.cells.any(reName.hasMatch)).firstOrNull;
    final nameIdx = header?.cells.indexWhere(reName.hasMatch) ?? -1;
    (String, double)? best;
    for (final r in rows) {
      if (r.th || r.cells.isEmpty || !RegExp(r'^\d+$').hasMatch(r.cells[0])) continue;
      final nm = nameIdx >= 0 && r.cells.length == header!.cells.length
          ? r.cells[nameIdx]
          : ([...r.cells.skip(1)]..sort((a, b) => b.length.compareTo(a.length))).firstOrNull ?? '';
      final sc = personSim(name, nm);
      final snrLink = RegExp(r'[?&](?:amp;)?snr=(\d+)', caseSensitive: false).firstMatch(r.raw)?.group(1);
      if (sc > 0 && (best == null || sc > best.$2)) best = (snrLink ?? r.cells[0], sc);
    }
    return best != null && best.$2 >= 0.6 ? best.$1 : null;
  }

  /// Página de uma partida (art=36): nomes, ratings, data e lances.
  Future<CrGamePage> gamePage(String id) async {
    final s = WebSession(c);
    final page = await s.fetch(Uri.parse('$crBase/PartieSuche.aspx?lan=1&art=36&id=$id'));
    _checkBlock(page);
    final body = page.text
        .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ');
    final mv = findMoveRun(stripTags(body)) ?? findMoveRun(decodeEntities(page.text.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(r'\n', ' ')));
    String? white, black;
    int? we, be;
    final bold = RegExp(r'<(b|strong)\b[^>]*>([^<]+)</\1>\s*(?:\((\d*)\))?\s*[-–]\s*<(b|strong)\b[^>]*>([^<]+)</\4>\s*(?:\((\d*)\))?',
            caseSensitive: false)
        .firstMatch(body);
    if (bold != null) {
      white = decodeEntities(bold.group(2)!).trim();
      we = int.tryParse(bold.group(3) ?? '');
      black = decodeEntities(bold.group(5)!).trim();
      be = int.tryParse(bold.group(6) ?? '');
    } else {
      final t = RegExp(r'([^()|]{3,60}?)\s*\((\d{0,4})\)\s*[-–]\s*([^()|]{3,60}?)\s*\((\d{0,4})\)').firstMatch(stripTags(body));
      if (t != null) {
        white = t.group(1)!.trim();
        we = int.tryParse(t.group(2)!);
        black = t.group(3)!.trim();
        be = int.tryParse(t.group(4)!);
      }
    }
    final plain = stripTags(body);
    final bi = black == null ? -1 : plain.indexOf(black);
    final dm = RegExp(r'(\d{2})\.(\d{2})\.(\d{4})').firstMatch(bi < 0 ? plain : plain.substring(bi));
    return CrGamePage(id, white, black, we, be, dm == null ? null : '${dm.group(3)}.${dm.group(2)}.${dm.group(1)}', mv?.$1 ?? '');
  }

  /// Detalhes do torneio: ritmo e se valeu rating FIDE.
  Future<(String?, bool?)> tournamentInfo(String tnr) async {
    final s = WebSession(c);
    final page = await _withLinks(s, Uri.parse('$crBase/tnr$tnr.aspx?lan=1&turdet=YES'));
    final d = <String, String>{};
    for (final m in RegExp(r'<tr\b[^>]*>([\s\S]*?)</tr>', caseSensitive: false).allMatches(page.text)) {
      final tds = [for (final c in RegExp(r'<td\b[^>]*>([\s\S]*?)</td>', caseSensitive: false).allMatches(m.group(1)!)) stripTags(c.group(1)!)];
      if (tds.length == 2 && tds[0].isNotEmpty && tds[0].length < 60 && tds[1].isNotEmpty) d[tds[0]] = tds[1];
    }
    final tcKey = d.keys.where((k) => RegExp('time control|bedenkzeit|ritmo|tempo', caseSensitive: false).hasMatch(k)).firstOrNull;
    String? kind;
    if (tcKey != null) {
      if (RegExp('blitz', caseSensitive: false).hasMatch(tcKey)) {
        kind = 'blitz';
      } else if (RegExp('rapid', caseSensitive: false).hasMatch(tcKey)) {
        kind = 'rapid';
      } else if (RegExp('standard|classical', caseSensitive: false).hasMatch(tcKey)) {
        kind = 'standard';
      }
    }
    final rcKey = d.keys.where((k) => RegExp(r'rating calculation|elo.?auswertung|wertung', caseSensitive: false).hasMatch(k)).firstOrNull;
    return (kind, rcKey == null ? null : RegExp('international|fide', caseSensitive: false).hasMatch(d[rcKey]!));
  }
}

final _sanRe = RegExp(r'^([KQRBN][a-h]?[1-8]?x?[a-h][1-8]|[a-h](?:x[a-h])?[1-8](?:=?[QRBN])?|O-O(?:-O)?|0-0(?:-0)?)[+#]?[!?]*$');

/// Maior sequência de lances "1. e4 e5 2. …" num texto: (lances, resultado).
(String, String?)? findMoveRun(String text) {
  final toks = text
      .replaceAllMapped(RegExp(r'(\d+)\.\.\.'), (m) => '${m.group(1)}... ')
      .replaceAllMapped(RegExp(r'(\d+)\.(?=\S)'), (m) => '${m.group(1)}. ')
      .split(RegExp(r'\s+'));
  (int, String, String?)? best;
  for (var i = 0; i < toks.length; i++) {
    if (toks[i] != '1.') continue;
    final run = <String>[];
    var j = i;
    String? result;
    while (j < toks.length) {
      final t = toks[j];
      if (RegExp(r'^\d+\.(\.\.)?$').hasMatch(t) || _sanRe.hasMatch(t)) {
        run.add(t);
        j++;
        continue;
      }
      if (RegExp(r'^(1-0|0-1|1/2-1/2|½-½|\*)$').hasMatch(t)) result = t == '½-½' ? '1/2-1/2' : t;
      break;
    }
    final n = run.where((t) => !RegExp(r'^\d+\.').hasMatch(t)).length;
    if (n >= 1 && (best == null || n > best.$1)) best = (n, run.join(' '), result);
  }
  return best == null ? null : (best.$2, best.$3);
}

String officialResult(double score, String color) =>
    score == 0.5 ? '1/2-1/2' : ((score == 1) == (color == 'white') ? '1-0' : '0-1');

/// PGN de uma partida do chess-results com a cor e o resultado oficiais da ficha.
String buildPgnFromPage(String tourName, String tourDate, String tnr, CrRound r, CrGamePage p, String me) {
  var white = p.white, black = p.black;
  if (white == null || black == null) {
    final c = r.color ?? 'white';
    white = c == 'white' ? me : r.opp;
    black = c == 'white' ? r.opp : me;
  }
  final color = r.color ?? (personSim(r.opp, white) > personSim(r.opp, black) ? 'black' : 'white');
  final result = r.res != null ? officialResult(r.res!, color) : '*';
  String q(String v) => v.replaceAll('"', "'");
  final tags = [
    ['Event', tourName.isEmpty ? 'tnr$tnr' : tourName],
    ['Site', 'https://chess-results.com/tnr$tnr.aspx?lan=1'],
    ['Date', p.date ?? (tourDate.isNotEmpty ? tourDate.replaceAll('-', '.') : '????.??.??')],
    ['Round', r.board.isNotEmpty ? '${r.rd}.${r.board}' : '${r.rd}'],
    ['White', white],
    ['Black', black],
    ['Result', result],
    if (p.whiteElo != null) ['WhiteElo', '${p.whiteElo}'],
    if (p.blackElo != null) ['BlackElo', '${p.blackElo}'],
    ['GameURL', 'https://chess-results.com/PartieSuche.aspx?lan=1&art=36&id=${p.id}'],
  ];
  return '${tags.map((e) => '[${e[0]} "${q(e[1])}"]').join('\n')}\n\n${p.moves} $result\n';
}

// ----------------------------------------------------------------- Lichess

class LiTour {
  LiTour({this.tourId, required this.tourSlug, this.roundSlug, this.roundId, this.name = '', this.date = '', this.online = false});
  String? tourId;
  final String tourSlug;
  final String? roundSlug, roundId;
  String name;
  String date;
  bool online;
}

class Lichess {
  Lichess(this.c);
  final http.Client c;

  Future<dynamic> _json(WebSession s, Uri u) async {
    for (var i = 0; i < 3; i++) {
      final r = await s.fetch(u, headers: {'Accept': 'application/json'});
      if (r.status == 429) {
        // o Lichess pede um minuto de espera depois de um 429
        await Future<void>.delayed(const Duration(seconds: 61));
        continue;
      }
      if (r.status == 404) return null;
      if (r.status >= 400) throw Exception('Lichess respondeu ${r.status}');
      return jsonDecode(r.text);
    }
    throw Exception('Lichess: muitas requisições; tente daqui a alguns minutos');
  }

  /// Torneios transmitidos do jogador. A página /fide/{id} lista exatamente os dele; se a
  /// Cloudflare barrar, usa a busca de transmissões pelo nome (o endpoint de jogador
  /// confirma depois, torneio a torneio). Devolve (torneios, 'html' | 'search').
  Future<(List<LiTour>, String)> tours(int fideId, String slug, List<String> queries, {int maxPages = 12}) async {
    final s = WebSession(c, pause: const Duration(milliseconds: 300));
    final out = <LiTour>[];
    final seen = <String>{};
    for (var page = 1; page <= maxPages; page++) {
      final path = slug.isNotEmpty ? '/fide/$fideId/${Uri.encodeComponent(slug)}' : '/fide/$fideId';
      final r = await s.fetch(Uri.parse('https://lichess.org$path${page > 1 ? '?page=$page' : ''}'));
      final head = r.text.length > 4000 ? r.text.substring(0, 4000) : r.text;
      if (r.status >= 400 || RegExp('Just a moment|cf_chl_opt').hasMatch(head)) break;
      var n = 0;
      for (final m in RegExp(r'''<a\b[^>]*href=["']/broadcast/([a-z0-9-]+)/([a-z0-9-]+)/([A-Za-z0-9]{8})["'][^>]*>([\s\S]*?)</a>''',
              caseSensitive: false)
          .allMatches(r.text)) {
        n++;
        if (!seen.add(m.group(1)!)) continue;
        final label = stripTags(m.group(4)!);
        out.add(LiTour(tourSlug: m.group(1)!, roundSlug: m.group(2), roundId: m.group(3), name: label.length > 160 ? label.substring(0, 160) : label));
      }
      final hasNext = RegExp('href=["\'][^"\']*/fide/$fideId[^"\']*[?&](?:amp;)?page=${page + 1}\\b', caseSensitive: false).hasMatch(r.text);
      if (n == 0 || !hasNext) break;
    }
    if (out.isNotEmpty) return (out, 'html');
    for (final q in queries) {
      for (var page = 1; page <= 20;) {
        dynamic d;
        try {
          d = await _json(s, Uri.https('lichess.org', '/api/broadcast/search', {'q': q, 'page': '$page'}));
        } on Exception {
          if (out.isEmpty) rethrow; // fica com o que já achou
          break;
        }
        if (d is! Map) break;
        for (final x in (d['currentPageResults'] as List?) ?? const []) {
          final t = x is Map ? x['tour'] : null;
          if (t is! Map || t['id'] == null || !seen.add('${t['slug']}')) continue;
          final round = x['round'] is Map ? x['round'] as Map : const {};
          out.add(LiTour(
            tourId: '${t['id']}',
            tourSlug: '${t['slug']}',
            roundSlug: round['slug'] as String?,
            roundId: round['id'] as String?,
            name: '${t['name'] ?? t['slug']}',
            date: _tourDate(t),
            online: _online(t),
          ));
        }
        final next = d['nextPage'];
        if (next is! num) break;
        page = next.toInt();
      }
    }
    return (out, 'search');
  }

  static String _tourDate(Map t) {
    final dates = t['dates'];
    if (dates is List && dates.isNotEmpty && dates.last is num) {
      return DateTime.fromMillisecondsSinceEpoch((dates.last as num).toInt()).toIso8601String().substring(0, 10);
    }
    return '';
  }

  static bool _online(Map t) {
    final info = t['info'] is Map ? t['info'] as Map : const {};
    return onlineRe.hasMatch('${t['name'] ?? ''} ${t['slug'] ?? ''} ${info['location'] ?? ''} ${info['format'] ?? ''}');
  }

  /// Partidas do jogador num torneio: o endpoint de jogador confirma (null = não jogou)
  /// e lista as partidas; o PGN de cada uma vem do estudo da rodada.
  Future<List<String>?> tourGames(LiTour t, int fideId, {int maxGames = 60}) async {
    final s = WebSession(c, pause: const Duration(milliseconds: 150));
    var tourId = t.tourId;
    if (tourId == null) {
      final round = await _json(s, Uri.parse('https://lichess.org/api/broadcast/${t.tourSlug}/${t.roundSlug}/${t.roundId}'));
      final tour = round is Map ? round['tour'] : null;
      if (tour is! Map) return null;
      tourId = '${tour['id']}';
      t.tourId = tourId;
      t.name = '${tour['name'] ?? t.name}';
      t.date = _tourDate(tour);
      t.online = _online(tour);
    }
    final player = await _json(s, Uri.parse('https://lichess.org/broadcast/$tourId/players/$fideId'));
    if (player is! Map) return null; // não jogou este torneio
    final games = ((player['games'] as List?) ?? const []).whereType<Map>().where((g) => g['ongoing'] != true).toList();
    final pgns = <String>[];
    for (final g in games.take(maxGames)) {
      final u = Uri.parse('https://lichess.org/api/study/${g['round']}/${g['id']}.pgn?comments=false&variations=false&clocks=true');
      var r = await s.fetch(u, headers: {'Accept': 'application/x-chess-pgn'});
      if (r.status == 429) {
        await Future<void>.delayed(const Duration(seconds: 30));
        r = await s.fetch(u, headers: {'Accept': 'application/x-chess-pgn'});
      }
      if (r.status < 400 && RegExp(r'\[Event|\[White').hasMatch(r.text)) pgns.add(r.text.trim());
    }
    return pgns;
  }
}
