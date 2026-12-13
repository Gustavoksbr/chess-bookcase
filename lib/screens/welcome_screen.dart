import 'package:flutter/material.dart';

import '../i18n.dart';
import '../settings.dart';
import '../theme.dart';

/// Primeira abertura: escolher o idioma e ver em três cartões o que o app faz.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // escuta as configurações aqui: a tela é const e o app não a reconstrói sozinho
    // quando só o "idioma escolhido" muda (ex.: voltar para a escolha de idioma)
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: AppSettings.instance,
          builder: (context, _) =>
              AppSettings.instance.lang == null ? const _LanguageStep() : const _IntroStep(),
        ),
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo({this.size = 96});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.22),
        child: Image.asset('assets/icon/logo-512.png', width: size, height: size),
      );
}

class _LanguageStep extends StatelessWidget {
  const _LanguageStep();

  void _pick(String lang) {
    setLang(lang);
    AppSettings.instance.lang = lang; // recria a tela já no idioma escolhido
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _Logo(),
            const SizedBox(height: 20),
            const Text('Rookcase',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: AppColors.textStrong)),
            const SizedBox(height: 4),
            const Text('the chess bookcase', style: TextStyle(fontSize: 15, color: AppColors.textMuted)),
            const SizedBox(height: 40),
            const Text('Escolha o idioma · Choose your language', textAlign: TextAlign.center),
            const SizedBox(height: 16),
            for (final e in kLanguages.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: SizedBox(
                  width: 260,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: () => _pick(e.key),
                    child: Text(e.value, style: const TextStyle(fontSize: 16)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _IntroStep extends StatelessWidget {
  const _IntroStep();

  @override
  Widget build(BuildContext context) {
    final en = appLang == 'en';
    final cards = en
        ? const [
            (Icons.collections_bookmark_outlined, 'A library in folders',
                'Keep tournament games, openings and studies. Import PGN files, Lichess studies and Chess.com collections.'),
            (Icons.person_search_outlined, 'Prep against opponents',
                'Type their Chess.com or Lichess username or FIDE player: the app downloads their games, over-the-board ones included, and builds a tree of what they play.'),
            (Icons.insights_outlined, 'Analyze and study',
                'Stockfish on your phone, opening explorer, variations and comments. Send games to Lichess studies whenever you want.'),
          ]
        : const [
            (Icons.collections_bookmark_outlined, 'Uma biblioteca em pastas',
                'Guarde partidas de torneios, aberturas e estudos. Importe PGN, estudos do Lichess e coleções do Chess.com.'),
            (Icons.person_search_outlined, 'Prep contra oponentes',
                'Digite o usuário do Chess.com ou do Lichess, ou o jogador FIDE: o app baixa as partidas dele, inclusive as presenciais, e monta a árvore do que ele joga.'),
            (Icons.insights_outlined, 'Analise e estude',
                'Stockfish no próprio celular, explorador de aberturas, variantes e comentários. Envie partidas para estudos do Lichess quando quiser.'),
          ];
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
            children: [
              const Center(child: _Logo(size: 72)),
              const SizedBox(height: 16),
              const Center(
                child: Text('Rookcase',
                    style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.textStrong)),
              ),
              const SizedBox(height: 6),
              Text(
                en
                    ? 'Your chess bookcase: games, openings and opponent prep, organized in folders and available offline.'
                    : 'Sua estante de xadrez: partidas, aberturas e preparação contra oponentes, organizadas em pastas e disponíveis offline.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, height: 1.4),
              ),
              const SizedBox(height: 24),
              for (final (icon, title, body) in cards)
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, color: AppColors.accent, size: 28),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(title,
                                  style: const TextStyle(
                                      fontSize: 15.5, fontWeight: FontWeight.w600, color: AppColors.textStrong)),
                              const SizedBox(height: 4),
                              Text(body, style: const TextStyle(fontSize: 13.5, height: 1.35)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                en
                    ? 'Free, no ads, open source. Your data stays on your phone.'
                    : 'Gratuito, sem anúncios, código aberto. Seus dados ficam no seu celular.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Row(
            children: [
              TextButton(
                onPressed: () => AppSettings.instance.lang = null,
                child: Text(kLanguages[appLang] ?? ''),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => AppSettings.instance.welcomed = true,
                child: Text(en ? 'Get started' : 'Começar'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
