import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'otb.dart';

/// Busca automática de partidas presenciais de um jogador FIDE, sem nada manual:
/// - Lichess: os torneios transmitidos em que ele jogou (página do jogador FIDE);
/// - chess-results: os torneios dele (busca pelo ID FIDE) e os PGNs que existirem.
///
/// Não há API oficial para isso: o app lê as páginas como um navegador, devagar
/// (uma página por segundo) e lembra o que já viu. Se um site mudar o layout, a
/// busca daquele site para de achar coisas e o resto continua funcionando.

class FoundTour {
  FoundTour({required this.key, required this.name, required this.source, required this.url, this.games = 0, this.pgn = false});

  /// 'li:<idTorneio>' ou 'cr:<tnr>'
  final String key;
  final String name;
  final String source; // 'lichess' | 'chess-results'
  final String url;
  int games;
  bool pgn;

  Map<String, dynamic> toJson() => {'key': key, 'name': name, 'source': source, 'url': url, 'games': games, 'pgn': pgn};
  factory FoundTour.fromJson(Map j) => FoundTour(
        key: '${j['key']}',
        name: '${j['name']}',
        source: '${j['source']}',
        url: '${j['url'] ?? ''}',
        games: (j['games'] as num?)?.toInt() ?? 0,
        pgn: j['pgn'] == true,
      );
}

/// Visita educada: uma página por segundo, com cookies (o chess-results precisa).
class PoliteClient {
  PoliteClient(this.c);
  final http.Client c;
  final _cookies = <String, String>{};
  DateTime _last = DateTime(2000);

  Future<void> _wait() async {
    final d = const Duration(milliseconds: 1000) - DateTime.now().difference(_last);
    if (d > Duration.zero) await Future<void>.delayed(d);
    _last = DateTime.now();
  }

  Map<String, String> get _headers => {
        'User-Agent': kOtbUa,
        'Accept-Language': 'pt-BR,pt;q=0.9,en;q=0.8',
        if (_cookies.isNotEmpty) 'Cookie': _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
      };

  void _keepCookies(http.BaseResponse r) {
    final raw = r.headers['set-cookie'];
    if (raw == null) return;
    for (final m in RegExp(r'(?:^|,\s*)([A-Za-z0-9_.\-]+)=([^;,]*)').allMatches(raw)) {
      final k = m.group(1)!;
      if (const {'path', 'expires', 'domain', 'samesite', 'max-age'}.contains(k.toLowerCase())) continue;
      _cookies[k] = m.group(2)!;
    }
  }

  /// GET seguindo redirecionamentos; devolve (url final, corpo).
  Future<(Uri, String)> get(Uri url) async {
    var u = url;
    for (var i = 0; i < 6; i++) {
      await _wait();
      final req = http.Request('GET', u)
        ..followRedirects = false
        ..headers.addAll(_headers);
      final res = await c.send(req).timeout(const Duration(seconds: 40));
      _keepCookies(res);
      final body = utf8.decode(await res.stream.toBytes(), allowMalformed: true);
      if (res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400)) {
        final loc = res.headers['location'];
        if (loc == null) break;
        u = u.resolve(loc);
        continue;
      }
      if (res.statusCode == 429) throw Exception('muitas requisições, tente mais tarde');
      if (res.statusCode >= 400) throw Exception('erro ${res.statusCode}');
      return (u, body);
    }
    throw Exception('redirecionamentos demais');
  }

  Future<(Uri, String)> post(Uri url, Map<String, String> form) async {
    await _wait();
    final req = http.Request('POST', url)
      ..followRedirects = false
      ..headers.addAll(_headers)
      ..bodyFields = form;
    final res = await c.send(req).timeout(const Duration(seconds: 40));
    _keepCookies(res);
    final body = utf8.decode(await res.stream.toBytes(), allowMalformed: true);
    if (res.statusCode >= 300 && res.statusCode < 400 && res.headers['location'] != null) {
      return get(url.resolve(res.headers['location']!));
    }
    if (res.statusCode >= 400) throw Exception('erro ${res.statusCode}');
    return (url, body);
  }
}

String _unescape(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&nbsp;', ' ')
    .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)));

String _text(String html) => _unescape(html.replaceAll(RegExp(r'<[^>]+>'), ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();

/// Links de uma página: (href absoluto, texto).
List<(Uri, String)> _links(Uri base, String html) {
  final out = <(Uri, String)>[];
  for (final m in RegExp(r'''<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>''', caseSensitive: false, dotAll: true)
      .allMatches(html)) {
    final href = _unescape(m.group(1)!);
    if (href.startsWith('javascript:') || href.startsWith('#')) continue;
    try {
      out.add((base.resolve(href), _text(m.group(2)!)));
    } catch (_) {}
  }
  return out;
}

/// Tira o PGN de uma resposta (pode vir puro ou dentro de uma página).
String? extractPgn(String body) {
  final i = body.indexOf('[Event ');
  if (i < 0) return null;
  var s = body.substring(i);
  if (s.contains('<')) {
    // PGN dentro de <textarea>, <pre> etc.
    final end = RegExp(r'</(textarea|pre|div|body)', caseSensitive: false).firstMatch(s);
    if (end != null) s = s.substring(0, end.start);
    s = _unescape(s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'<[^>]+>'), ''));
  }
  return s.trim().isEmpty ? null : s;
}

// ----------------------------------------------------------------- Lichess

/// Torneios transmitidos no Lichess em que o jogador FIDE jogou (mais recentes primeiro).
Future<List<FoundTour>> lichessFideTours(PoliteClient pc, int fideId, {int maxPages = 5}) async {
  // o endereço tem o nome do jogador; um nome qualquer redireciona para o certo
  final (first, html1) = await pc.get(Uri.https('lichess.org', '/fide/$fideId/x'));
  final found = <String, FoundTour>{};
  final roundRe = RegExp(r'^/broadcast/([^/]+)/([^/]+)/([A-Za-z0-9]{8})$');
  final tourRe = RegExp(r'^/broadcast/([^/]+)/([A-Za-z0-9]{8})$');

  Future<void> scan(Uri base, String html) async {
    for (final (u, text) in _links(base, html)) {
      if (!u.host.contains('lichess.org')) continue;
      final t = tourRe.firstMatch(u.path);
      if (t != null) {
        found.putIfAbsent('li:${t.group(2)}',
            () => FoundTour(key: 'li:${t.group(2)}', name: text.isEmpty ? t.group(1)! : text, source: 'lichess', url: '$u'));
        continue;
      }
      final r = roundRe.firstMatch(u.path);
      if (r == null || found.values.any((f) => f.url == '$u')) continue;
      // cartão aponta para a última rodada: pergunta ao Lichess de qual torneio ela é
      try {
        final (_, body) = await pc.get(Uri.https('lichess.org', '/api/broadcast/${r.group(1)}/${r.group(2)}/${r.group(3)}'));
        final j = jsonDecode(body);
        final tour = j is Map ? j['tour'] : null;
        if (tour is Map && tour['id'] != null) {
          final key = 'li:${tour['id']}';
          found.putIfAbsent(key,
              () => FoundTour(key: key, name: '${tour['name'] ?? text}', source: 'lichess', url: 'https://lichess.org/broadcast/${tour['slug'] ?? '-'}/${tour['id']}'));
        }
      } catch (_) {}
    }
  }

  await scan(first, html1);
  for (var p = 2; p <= maxPages; p++) {
    final before = found.length;
    final (u, html) = await pc.get(first.replace(queryParameters: {'page': '$p'}));
    await scan(u, html);
    if (found.length == before) break; // acabaram as páginas
  }
  return found.values.toList();
}

// ------------------------------------------------------------ chess-results

class _Form {
  _Form(this.action, this.fields, this.submits);
  final Uri action;
  final Map<String, String> fields;
  final List<(String, String)> submits; // (name, value)
}

_Form? _parseForm(Uri base, String html) {
  final f = RegExp(r'<form\b[^>]*>', caseSensitive: false).firstMatch(html);
  if (f == null) return null;
  final action = RegExp(r'''action\s*=\s*["']([^"']*)["']''', caseSensitive: false).firstMatch(f.group(0)!)?.group(1) ?? '';
  final fields = <String, String>{};
  final submits = <(String, String)>[];
  String? attr(String tag, String name) =>
      RegExp('$name\\s*=\\s*["\']([^"\']*)["\']', caseSensitive: false).firstMatch(tag)?.group(1);
  for (final m in RegExp(r'<input\b[^>]*>', caseSensitive: false).allMatches(html)) {
    final tag = m.group(0)!;
    final name = attr(tag, 'name');
    if (name == null) continue;
    final type = (attr(tag, 'type') ?? 'text').toLowerCase();
    final value = _unescape(attr(tag, 'value') ?? '');
    if (type == 'submit' || type == 'image') {
      submits.add((name, value));
    } else if (type == 'checkbox' || type == 'radio') {
      if (RegExp(r'\bchecked\b', caseSensitive: false).hasMatch(tag)) fields[name] = value.isEmpty ? 'on' : value;
    } else {
      fields[name] = value;
    }
  }
  for (final m in RegExp(r'<select\b([^>]*)>(.*?)</select>', caseSensitive: false, dotAll: true).allMatches(html)) {
    final name = attr(m.group(1)!, 'name');
    if (name == null) continue;
    final opts = RegExp(r'<option\b([^>]*)>', caseSensitive: false).allMatches(m.group(2)!).toList();
    if (opts.isEmpty) continue;
    final sel = opts.firstWhere((o) => RegExp(r'\bselected\b', caseSensitive: false).hasMatch(o.group(1)!), orElse: () => opts.first);
    fields[name] = _unescape(attr(sel.group(1)!, 'value') ?? '');
  }
  return _Form(base.resolve(_unescape(action)), fields, submits);
}

/// Torneios do jogador no chess-results, pela busca de jogadores (ID FIDE).
Future<List<(FoundTour, Uri)>> chessResultsTours(PoliteClient pc, int fideId) async {
  final (page, html) = await pc.get(Uri.https('chess-results.com', '/SpielerSuche.aspx', {'lan': '10'}));
  final form = _parseForm(page, html);
  if (form == null) throw Exception('não achei o formulário de busca (o site mudou?)');
  final fideField = form.fields.keys.firstWhere((k) => k.toLowerCase().contains('fide'),
      orElse: () => throw Exception('não achei o campo do ID FIDE (o site mudou?)'));
  final submit = form.submits.firstWhere(
      (s) => RegExp(r'such|search|busca|procur', caseSensitive: false).hasMatch('${s.$1} ${s.$2}'),
      orElse: () => form.submits.isNotEmpty ? form.submits.first : throw Exception('não achei o botão de busca'));
  final body = {...form.fields, fideField: '$fideId', submit.$1: submit.$2};
  final (resUrl, res) = await pc.post(form.action, body);
  final out = <String, (FoundTour, Uri)>{};
  for (final (u, text) in _links(resUrl, res)) {
    final m = RegExp(r'tnr(\d+)\.aspx', caseSensitive: false).firstMatch(u.path);
    if (m == null) continue;
    final key = 'cr:${m.group(1)}';
    // o link da busca já aponta para a ficha do jogador naquele torneio (com as rodadas dele)
    out.putIfAbsent(key, () => (FoundTour(key: key, name: text.isEmpty ? 'Torneio ${m.group(1)}' : text, source: 'chess-results', url: '$u'), u));
  }
  return out.values.toList();
}

/// Nome do torneio e os PGNs que a ficha do jogador num torneio do chess-results oferece.
Future<(String?, List<String>)> chessResultsCard(PoliteClient pc, Uri playerCard, {int maxGames = 15}) async {
  final (base, html) = await pc.get(playerCard);
  // título: "Chess-Results Server Chess-results.com - <torneio>"
  final title = RegExp(r'<title>(.*?)</title>', caseSensitive: false, dotAll: true).firstMatch(html)?.group(1);
  final name = title == null ? null : _text(title).replaceFirst(RegExp(r'^.*?chess-results\.com\s*-\s*', caseSensitive: false), '');
  final direct = extractPgn(html);
  final links = _links(base, html)
      .where((l) =>
          RegExp(r'pgn|partie', caseSensitive: false).hasMatch(l.$1.toString()) ||
          RegExp(r'^\s*pgn\s*$', caseSensitive: false).hasMatch(l.$2))
      .map((l) => l.$1)
      .toSet()
      .take(maxGames);
  final out = <String>[if (direct != null) direct];
  for (final u in links) {
    try {
      final (_, body) = await pc.get(u);
      final p = extractPgn(body);
      if (p != null) out.add(p);
    } catch (_) {}
  }
  return (name == null || name.isEmpty ? null : name, out);
}
