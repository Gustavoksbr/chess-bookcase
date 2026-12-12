import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../prep/opponents.dart' show AccountError, verifyAccount;
import '../theme.dart';
import '../i18n.dart';

const _ua = 'ChessBookcase (Android app; github.com/Gustavoksbr/chess-bookcase)';

/// Sugestões de usuários do Lichess enquanto digita (nome e título).
Future<List<(String, String)>> lichessAutocomplete(String term) async {
  final r = await http
      .get(Uri.https('lichess.org', '/api/player/autocomplete', {'term': term, 'object': 'true'}),
          headers: {'User-Agent': _ua})
      .timeout(const Duration(seconds: 10));
  if (r.statusCode != 200) return [];
  final j = jsonDecode(utf8.decode(r.bodyBytes));
  final list = j is Map ? j['result'] : j;
  if (list is! List) return [];
  return [
    for (final e in list)
      if (e is Map) ('${e['name'] ?? e['id']}', '${e['title'] ?? ''}')
      else if (e is String) (e, '')
  ];
}

/// Campo de usuário com lista de sugestões embaixo.
/// Lichess: contas que começam com o que você digitou.
/// Chess.com: a API só acha o nome exato, então aparece a conta quando o nome bate (como na busca de membros).
class AccountField extends StatefulWidget {
  const AccountField({
    super.key,
    required this.site,
    required this.label,
    required this.controller,
    required this.onVerified,
  });

  final String site; // 'chesscom' | 'lichess'
  final String label;
  final TextEditingController controller;

  /// Chamado com o usuário escolhido da lista (já conferido).
  final ValueChanged<String> onVerified;

  @override
  State<AccountField> createState() => _AccountFieldState();
}

class _AccountFieldState extends State<AccountField> {
  Timer? _debounce;
  List<(String, String)> _items = [];
  String _note = '';
  bool _loading = false;
  int _seq = 0;
  bool _picked = false;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _changed(String v) {
    _picked = false;
    _debounce?.cancel();
    final term = v.trim();
    if (term.length < 3) {
      setState(() {
        _items = [];
        _note = '';
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 450), () => _lookup(term));
  }

  Future<void> _lookup(String term) async {
    final seq = ++_seq;
    setState(() => _loading = true);
    var items = <(String, String)>[];
    var note = '';
    try {
      if (widget.site == 'lichess') {
        items = (await lichessAutocomplete(term)).take(6).toList();
        if (items.isEmpty) note = 'Nenhuma conta no Lichess começa com "$term".';
      } else {
        final summary = await verifyAccount('chesscom', term);
        items = [(summary.split(' · ').first.split(' (').first, summary)];
      }
    } on AccountError catch (e) {
      note = e.offline ? 'Sem conexão para procurar.' : 'Nenhuma conta com esse nome exato no Chess.com.';
    } catch (_) {
      note = 'Sem conexão para procurar.';
    }
    if (!mounted || seq != _seq || _picked) return;
    setState(() {
      _items = items;
      _note = note;
      _loading = false;
    });
  }

  void _pick(String user) {
    _picked = true;
    widget.controller.text = user;
    widget.controller.selection = TextSelection.collapsed(offset: user.length);
    widget.onVerified(user);
    setState(() {
      _items = [];
      _note = '';
      _loading = false;
    });
    FocusScope.of(context).unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr(widget.label), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
      const SizedBox(height: 4),
      TextField(
        controller: widget.controller,
        autocorrect: false,
        enableSuggestions: false,
        onChanged: _changed,
        decoration: InputDecoration(
          suffixIcon: _loading
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
              : _picked
                  ? const Icon(Icons.check_circle, color: AppColors.good)
                  : null,
        ),
      ),
      if (_items.isNotEmpty)
        Material(
          color: AppColors.background,
          child: Column(children: [
            for (final (user, detail) in _items)
              ListTile(
                dense: true,
                leading: const Icon(Icons.person_outline, size: 20),
                title: Text(tr(detail.isNotEmpty && widget.site == 'lichess' ? '$detail $user' : user),
                    style: const TextStyle(color: AppColors.textStrong)),
                subtitle: tr(widget.site == 'chesscom' ? Text(tr(detail), maxLines: 2) : null),
                onTap: () => _pick(user),
              ),
          ]),
        ),
      if (_note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(tr(_note), style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        ),
    ]);
  }
}
