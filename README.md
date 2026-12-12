# Rookcase — the chess bookcase

Sua estante de xadrez para Android: partidas, aberturas e preparação contra oponentes, organizadas em pastas e disponíveis offline. Em português e inglês.

*Your chess bookcase for Android: games, openings and opponent prep, organized in folders and available offline. In English and Portuguese.*

## Principais recursos

- **Biblioteca em pastas**: partidas de torneios, aberturas e estudos. Importa PGN (colado ou arquivo), estudos do Lichess e coleções do Chess.com.
- **Preparação contra oponentes**: digite o usuário do Chess.com ou do Lichess, ou o jogador FIDE. O app baixa as partidas dele em segundo plano, inclusive as presenciais (transmissões do Lichess e chess-results), e monta a árvore do que ele joga, com filtros por cor, ritmo, período e rating.
- **Analise e estude**: Stockfish 19 no próprio celular, explorador de aberturas (mestres, Lichess, tablebase), variantes, comentários e anotações no estilo do Lichess.
- **Modo Editar** salva tudo automaticamente; **modo Analisar** é rascunho até você salvar.
- **Exportar**: PGN (partida, pasta ou biblioteca inteira), backup que recria as pastas e envio para estudos do Lichess.
- Gratuito, sem anúncios, código aberto. Seus dados ficam no seu celular ([política de privacidade](https://gustavoksbr.github.io/chess-bookcase/privacy.html)).

## Instalar no celular

Baixe o `rookcase.apk` da [última release](../../releases/latest) e abra no Android (permita "instalar apps desconhecidos" se o celular pedir). Novas versões instalam por cima, sem perder os dados. Também dá para acompanhar as versões pelo [Obtainium](https://github.com/ImranR98/Obtainium) com o endereço deste repositório.

## Como é feito

App Flutter usando as bibliotecas de código aberto do Lichess:
[chessground](https://github.com/lichess-org/flutter-chessground) (tabuleiro),
[dartchess](https://github.com/lichess-org/dartchess) (regras e PGN),
[multistockfish](https://github.com/lichess-org/dart-multistockfish) (Stockfish) e a
[base de aberturas](https://github.com/lichess-org/chess-openings). Os dados ficam em SQLite no celular.

O APK é gerado pelo GitHub Actions (`.github/workflows/android.yml`) a cada push na `main`. O projeto Android é criado no CI com `flutter create` e ajustado por `tool/patch_android.py`.

Para rodar localmente: `flutter create --platforms=android --org com.gustavoksbr --project-name chess_bookcase . && python3 tool/patch_android.py && flutter run`.

## Licença

GPL-3.0 (mesma licença do chessground, dartchess e Stockfish).
