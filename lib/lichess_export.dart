import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'chess/pgn_io.dart';
import 'db/models.dart';
import 'widgets/common.dart';

/// Enviar partidas para o Lichess: abrir uma partida na análise (sem conta) e criar ou
/// completar estudos na conta do usuário (login oficial do Lichess, OAuth com PKCE: o app
/// nunca vê a senha, só recebe uma permissão de escrever estudos).
///
/// O Chess.com não tem API de escrita; para ele fica o "Exportar PGN".

const _host = 'https://lichess.org';
const _clientId = 'chess-bookcase';
const redirectUri = 'com.gustavoksbr.chessbookcase://oauth/callback';
const _ua = 'ChessBookcase (github.com/Gustavoksbr/chess-bookcase)';

class LichessAccount {
  LichessAccount._();
  static final instance = LichessAccount._();

  String? token;
  String? user;
  Completer<Uri>? _pending;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    token = p.getString('lichess_token');
    user = p.getString('lichess_user');
  }

  bool get connected => token != null && token!.isNotEmpty;

  Map<String, String> get _auth => {'User-Agent': _ua, if (connected) 'Authorization': 'Bearer $token'};

  Future<void> _save(String? t, String? u) async {
    token = t;
    user = u;
    final p = await SharedPreferences.getInstance();
    if (t == null) {
      await p.remove('lichess_token');
      await p.remove('lichess_user');
    } else {
      await p.setString('lichess_token', t);
      await p.setString('lichess_user', u ?? '');
    }
  }

  /// O navegador voltou para o app com com.gustavoksbr.chessbookcase://oauth/callback?code=…
  bool handleCallback(String route) {
    if (!route.contains('code=') && !route.contains('error=')) return false;
    final uri = Uri.parse(route.startsWith('/') ? 'com.gustavoksbr.chessbookcase://oauth$route' : route);
    final p = _pending;
    if (p != null && !p.isCompleted) p.complete(uri);
    return true;
  }

  static String _random(int n) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static String challengeFor(String verifier) =>
      base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');

  /// Login pelo navegador. Devolve o erro (ou null se deu certo).
  Future<String?> login() async {
    final verifier = _random(64);
    final state = _random(24);
    final url = Uri.parse('$_host/oauth').replace(queryParameters: {
      'response_type': 'code',
      'client_id': _clientId,
      'redirect_uri': redirectUri,
      'code_challenge_method': 'S256',
      'code_challenge': challengeFor(verifier),
      'scope': 'study:read study:write',
      'state': state,
    });
    _pending = Completer<Uri>();
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) return 'não consegui abrir o navegador';
    final Uri back;
    try {
      back = await _pending!.future.timeout(const Duration(minutes: 10));
    } on TimeoutException {
      return 'o login não voltou para o app';
    }
    if (back.queryParameters['state'] != state) return 'resposta do login não confere';
    final code = back.queryParameters['code'];
    if (code == null) return back.queryParameters['error_description'] ?? 'login cancelado';
    final r = await http.post(Uri.parse('$_host/api/token'), headers: {'User-Agent': _ua}, body: {
      'grant_type': 'authorization_code',
      'code': code,
      'code_verifier': verifier,
      'redirect_uri': redirectUri,
      'client_id': _clientId,
    });
    if (r.statusCode != 200) return 'o Lichess recusou o login (${r.statusCode})';
    final t = (jsonDecode(r.body) as Map)['access_token'] as String?;
    if (t == null) return 'o Lichess não mandou a permissão';
    return _finish(t);
  }

  /// Alternativa: token pessoal criado no site (lichess.org/account/oauth/token).
  Future<String?> useToken(String t) => _finish(t.trim());

  Future<String?> _finish(String t) async {
    final r = await http.get(Uri.parse('$_host/api/account'), headers: {'User-Agent': _ua, 'Authorization': 'Bearer $t'});
    if (r.statusCode != 200) return 'token não aceito pelo Lichess (${r.statusCode})';
    await _save(t, (jsonDecode(r.body) as Map)['username'] as String?);
    return null;
  }

  Future<void> logout() async {
    if (connected) {
      try {
        await http.delete(Uri.parse('$_host/api/token'), headers: _auth);
      } catch (_) {}
    }
    await _save(null, null);
  }

  Future<http.Response> _send(String method, String path, {Map<String, String>? body}) async {
    for (var i = 0; i < 3; i++) {
      final req = http.Request(method, Uri.parse('$_host$path'))..headers.addAll(_auth);
      if (body != null) req.bodyFields = body;
      final r = await http.Response.fromStream(await req.send());
      if (r.statusCode == 429 && i < 2) {
        await Future<void>.delayed(const Duration(seconds: 61));
        continue;
      }
      if (r.statusCode == 401) await _save(null, null);
      return r;
    }
    throw StateError('unreachable');
  }

  String _err(http.Response r) {
    try {
      final j = jsonDecode(r.body);
      if (j is Map && j['error'] != null) return '${j['error']}';
    } catch (_) {}
    if (r.statusCode == 401) return 'a conexão com o Lichess expirou; entre de novo';
    return 'o Lichess respondeu ${r.statusCode}';
  }

  /// Estudos do usuário (os privados também, com study:read).
  Future<List<(String id, String name)>> myStudies() async {
    final r = await _send('GET', '/api/study/by/${user ?? ''}');
    if (r.statusCode != 200) throw Exception(_err(r));
    final out = <(String, String)>[];
    for (final line in const LineSplitter().convert(r.body)) {
      if (line.trim().isEmpty) continue;
      final j = jsonDecode(line) as Map;
      out.add(('${j['id']}', '${j['name']}'));
    }
    return out;
  }

  /// Cria um estudo e devolve (id, id do capítulo vazio que o Lichess cria junto).
  Future<(String, String?)> createStudy(String name, String visibility) async {
    final r = await _send('POST', '/api/study', body: {
      'name': name.length > 100 ? name.substring(0, 100) : name,
      'visibility': visibility,
      'computer': 'everyone',
      'explorer': 'everyone',
      'cloneable': 'everyone',
      'shareable': 'everyone',
      'chat': 'member',
    });
    if (r.statusCode != 200) throw Exception(_err(r));
    final id = '${(jsonDecode(r.body) as Map)['id']}';
    String? chapter;
    final pgn = await _send('GET', '/api/study/$id.pgn');
    if (pgn.statusCode == 200) {
      chapter = RegExp(r'\[ChapterURL "[^"]*/([A-Za-z0-9]{8})"\]').firstMatch(pgn.body)?.group(1);
    }
    return (id, chapter);
  }

  /// Importa PGNs como capítulos (o Lichess aceita até 64 capítulos por estudo).
  Future<int> importChapters(String studyId, List<String> pgns, {void Function(int done)? progress}) async {
    var done = 0;
    for (var i = 0; i < pgns.length; i += 8) {
      final batch = pgns.sublist(i, min(i + 8, pgns.length));
      final r = await _send('POST', '/api/study/$studyId/import-pgn', body: {'pgn': batch.join('\n\n\n')});
      if (r.statusCode != 200) {
        if (done == 0) throw Exception(_err(r));
        break;
      }
      final j = jsonDecode(r.body);
      done += j is Map && j['chapters'] is List ? (j['chapters'] as List).length : batch.length;
      progress?.call(done);
      if (j is Map && j['error'] != null) break; // estudo cheio
    }
    return done;
  }

  Future<void> deleteChapter(String studyId, String chapterId) async {
    try {
      await _send('DELETE', '/api/study/$studyId/$chapterId');
    } catch (_) {}
  }

  /// Importa uma partida na análise do Lichess (pública) e devolve o link.
  Future<String> importGame(String pgn) async {
    final r = await _send('POST', '/api/import', body: {'pgn': pgn});
    if (r.statusCode != 200) throw Exception(_err(r));
    final j = jsonDecode(r.body) as Map;
    return '${j['url'] ?? '$_host/${j['id']}'}';
  }
}

String _msg(Object e) => '$e'.replaceFirst('Exception: ', '');

/// PGN de uma partida para o Lichess (variações e comentários vão junto nos estudos).
String _pgnFor(GameRecord g) => exportPgn(g).trim();

/// Garante a conta do Lichess conectada (login pelo navegador ou token pessoal).
Future<bool> ensureLichessLogin(BuildContext context) async {
  final acc = LichessAccount.instance;
  if (acc.connected) return true;
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Conectar ao Lichess'),
      content: const Text('Para criar estudos na sua conta, entre no Lichess. O login é no site do Lichess: '
          'o app não vê sua senha, só ganha permissão de ler e escrever seus estudos. Dá para desconectar '
          'nas Configurações.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, 'token'), child: const Text('Usar token')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, 'login'), child: const Text('Entrar')),
      ],
    ),
  );
  if (choice == null || !context.mounted) return false;
  String? err;
  if (choice == 'login') {
    err = await acc.login();
  } else {
    await launchUrl(
        Uri.parse('$_host/account/oauth/token/create?scopes[]=study:read&scopes[]=study:write&description=Chess+Bookcase'),
        mode: LaunchMode.externalApplication);
    if (!context.mounted) return false;
    final t = await askText(context, title: 'Cole o token do Lichess', hint: 'lip_…', confirm: 'Conectar');
    if (t == null || t.isEmpty) return false;
    err = await acc.useToken(t);
  }
  if (!context.mounted) return false;
  if (err != null) {
    toast(context, 'Lichess: $err', important: true);
    return false;
  }
  toast(context, 'Conectado ao Lichess como ${acc.user}.', important: true);
  return true;
}

/// "Abrir no Lichess": importa a partida (só a linha principal) na análise e abre.
Future<void> openInLichess(BuildContext context, GameRecord g) async {
  final url = await withLoading(context, 'Enviando para o Lichess…', () async {
    try {
      return await LichessAccount.instance.importGame(_pgnFor(g));
    } catch (e) {
      return 'erro:${_msg(e)}';
    }
  });
  if (url == null || !context.mounted) return;
  if (url.startsWith('erro:')) {
    toast(context, 'Lichess: ${url.substring(5)}', important: true);
    return;
  }
  await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// "Enviar para estudo do Lichess": novo estudo ou um dos seus; 64 capítulos por estudo.
Future<void> sendToLichessStudy(BuildContext context, List<GameRecord> games, {required String suggestedName}) async {
  if (games.isEmpty) {
    toast(context, 'Nenhuma partida para enviar.', important: true);
    return;
  }
  if (!await ensureLichessLogin(context) || !context.mounted) return;
  final acc = LichessAccount.instance;
  final pgns = [for (final g in games) _pgnFor(g)];

  final target = await showModalBottomSheet<_Target>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _TargetSheet(count: pgns.length, suggestedName: suggestedName),
  );
  if (target == null || !context.mounted) return;

  final result = await withLoading<(int, List<String>, String?)>(context, 'Enviando ${pgns.length} partidas para o Lichess…', () async {
    try {
      final links = <String>[];
      var sent = 0;
      if (target.studyId != null) {
        sent = await acc.importChapters(target.studyId!, pgns);
        links.add('$_host/study/${target.studyId}');
      } else {
        final parts = (pgns.length / 64).ceil();
        for (var p = 0; p < parts; p++) {
          final chunk = pgns.sublist(p * 64, min((p + 1) * 64, pgns.length));
          final name = parts > 1 ? '${target.name} (${p + 1})' : target.name;
          final (id, empty) = await acc.createStudy(name, target.visibility);
          final n = await acc.importChapters(id, chunk);
          if (n > 0 && empty != null) await acc.deleteChapter(id, empty);
          sent += n;
          links.add('$_host/study/$id');
        }
      }
      return (sent, links, null);
    } catch (e) {
      return (0, <String>[], _msg(e));
    }
  });
  if (result == null || !context.mounted) return;
  final (sent, links, err) = result;
  if (err != null) {
    toast(context, 'Lichess: $err', important: true);
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Estudo no Lichess'),
      content: Text(sent < pgns.length
          ? '$sent de ${pgns.length} partidas enviadas (o estudo encheu: o Lichess aceita até 64 capítulos).'
          : '$sent partidas enviadas${links.length > 1 ? ' em ${links.length} estudos' : ''}.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fechar')),
        for (var i = 0; i < links.length && i < 3; i++)
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              launchUrl(Uri.parse(links[i]), mode: LaunchMode.externalApplication);
            },
            child: Text(links.length > 1 ? 'Abrir ${i + 1}' : 'Abrir'),
          ),
      ],
    ),
  );
}

class _Target {
  _Target.newStudy(this.name, this.visibility) : studyId = null;
  _Target.existing(this.studyId, this.name) : visibility = '';
  final String? studyId;
  final String name;
  final String visibility;
}

class _TargetSheet extends StatefulWidget {
  const _TargetSheet({required this.count, required this.suggestedName});
  final int count;
  final String suggestedName;

  @override
  State<_TargetSheet> createState() => _TargetSheetState();
}

class _TargetSheetState extends State<_TargetSheet> {
  late final _name = TextEditingController(text: widget.suggestedName);
  String _visibility = 'unlisted';
  List<(String, String)>? _studies;
  String? _error;

  @override
  void initState() {
    super.initState();
    LichessAccount.instance.myStudies().then((s) {
      if (mounted) setState(() => _studies = s);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = _msg(e));
    });
  }

  @override
  Widget build(BuildContext context) {
    final acc = LichessAccount.instance;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text('Enviar ${widget.count} ${widget.count == 1 ? 'partida' : 'partidas'} para o Lichess',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              Text('Conta: ${acc.user}', style: const TextStyle(fontSize: 12.5)),
              const SizedBox(height: 12),
              const Text('Novo estudo', style: TextStyle(fontWeight: FontWeight.w600)),
              TextField(controller: _name, decoration: const InputDecoration(labelText: 'Nome do estudo')),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'unlisted', label: Text('Com link')),
                  ButtonSegment(value: 'private', label: Text('Privado')),
                  ButtonSegment(value: 'public', label: Text('Público')),
                ],
                selected: {_visibility},
                onSelectionChanged: (s) => setState(() => _visibility = s.first),
              ),
              if (widget.count > 64)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('O Lichess aceita 64 capítulos por estudo: serão ${(widget.count / 64).ceil()} estudos.',
                      style: const TextStyle(fontSize: 12.5)),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Criar estudo e enviar'),
                onPressed: () {
                  final n = _name.text.trim();
                  if (n.length < 2) return;
                  Navigator.pop(context, _Target.newStudy(n, _visibility));
                },
              ),
              const Divider(height: 28),
              const Text('Ou acrescentar a um estudo seu', style: TextStyle(fontWeight: FontWeight.w600)),
              if (_error != null)
                Padding(padding: const EdgeInsets.all(8), child: Text('Não consegui listar: $_error'))
              else if (_studies == null)
                const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
              else if (_studies!.isEmpty)
                const Padding(padding: EdgeInsets.all(8), child: Text('Você ainda não tem estudos.'))
              else
                for (final (id, name) in _studies!)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.menu_book_outlined),
                    title: Text(name),
                    onTap: () => Navigator.pop(context, _Target.existing(id, name)),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
