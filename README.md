# Chess Bookcase

Biblioteca **offline** de partidas de xadrez para Android: crie pastas (ex.: "Torneio Floripa 2020"), subpastas, adicione partidas e navegue de uma análise para outra sem passar pelo explorador de arquivos.

## Principais recursos

- **Pastas e subpastas** com informações opcionais (evento, local, datas, ritmo) e placar automático.
- **Partidas** digitadas no tabuleiro, importadas de PGN (colado ou arquivo, uma ou várias) ou a partir de um FEN.
- **Modo Editar** – tudo o que você faz é salvo automaticamente.
- **Modo Analisar** – rascunho: nada altera a partida salva até você tocar em *Salvar*; *Descartar* volta ao estado anterior.
- **Stockfish 19** no próprio celular (versão lite embutida ou rede completa para baixar), com várias linhas, threads, hash, análise infinita, seta do melhor lance e barra de avaliação.
- Variantes, comentários e anotações (!, ?, !!, ??, !?, ?!) no estilo do Lichess.
- Informações da partida como na biblioteca do Chess.com: jogadores, ratings, cor que você jogou, resultado e motivo, ritmo, torneio, rodada, data, abertura (detectada automaticamente), etiquetas e notas.
- Atalhos para a partida anterior/seguinte da mesma pasta.
- Exportação em PGN (partida, pasta ou biblioteca inteira) e backup que recria as pastas.

## Instalar no celular

Baixe o `chess-bookcase.apk` da [última release](../../releases/latest) e abra no Android (permita "instalar apps desconhecidos" se o celular pedir). Novas versões instalam por cima, sem perder os dados.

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
