import 'i18n_en.dart';

/// Tradução da interface. O texto em português do código é a chave; em inglês, procura
/// em [kEn] — primeiro exato, depois por padrões com "{}" (para textos com números e
/// nomes no meio). O que não estiver no dicionário fica em português.
String appLang = 'pt';

const kLanguages = {'pt': 'Português', 'en': 'English'};

final _cache = <String, String>{};
List<(RegExp, String)>? _patterns;

void setLang(String lang) {
  appLang = kLanguages.containsKey(lang) ? lang : 'en';
  _cache.clear();
}

String tr(String s) {
  if (appLang == 'pt' || s.isEmpty) return s;
  final c = _cache[s];
  if (c != null) return c;
  if (_cache.length > 3000) _cache.clear();
  return _cache[s] = _translate(s, 0);
}

String _translate(String s, int depth) {
  final e = kEn[s];
  if (e != null) return e;
  if (depth > 2 || s.length > 600) return s;
  for (final (re, en) in _patterns ??= _build()) {
    final m = re.firstMatch(s);
    if (m == null) continue;
    var i = 0;
    return en.replaceAllMapped('{}', (_) => _translate(m.group(++i) ?? '', depth + 1));
  }
  return s;
}

List<(RegExp, String)> _build() {
  final out = <(RegExp, String, int)>[];
  for (final e in kEn.entries) {
    if (!e.key.contains('{}')) continue;
    final parts = e.key.split('{}');
    final fixed = parts.join();
    final letters = RegExp(r'[A-Za-zÀ-ú]').allMatches(fixed).length;
    if (letters == 0) continue; // "{} · {}" e afins: genérico demais
    // padrões curtos só aceitam números no lugar do {} (evita traduzir pedaços de nomes)
    final ph = letters < 6 ? r'([-+]?\d[\d.,]*)' : r'(.+?)';
    final src = '^${parts.map(RegExp.escape).join(ph)}\$';
    out.add((RegExp(src, dotAll: true), e.value, fixed.length));
  }
  out.sort((a, b) => b.$3.compareTo(a.$3));
  return [for (final (r, v, _) in out) (r, v)];
}
