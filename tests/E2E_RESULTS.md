# Closed-loop end-to-end test

Linux x86-64. Pieces, coordinates and surrounding UI were extracted from the two real ChessAIRumble screenshots. Each frame was rendered at 512 px width with last-move highlights, coordinates, the speech bubble and avatar, and the bottom bar.

30 games: six per opponent, alternating colours, with flipped boards when ChessDaD played black. Both sides used one thread, 16 MB hash and 60 ms per move. ChessDaD used MultiPV 3; the opponent used MultiPV 1. A game was adjudicated after three consecutive evaluations of at least +12 or at most -12, or at 100 plies based on material (a difference of at least three pawns).

| Opponent | W/D/L | Correct squares | Exact boards | Avg latency (ms) | Blunders warned | Adjudicated games |
|---|---|---|---|---|---|---|
| Skill 3 | 6/0/0 | 24256/24256 | 379/379 | 105.93 | 6/6 | 6 |
| Skill 10 | 4/2/0 | 38016/38016 | 594/594 | 104.64 | 6/6 | 6 |
| UCI_Elo 2000 | 6/0/0 | 30464/30464 | 476/476 | 105.77 | 6/6 | 6 |
| UCI_Elo 2500 | 5/1/0 | 30336/30336 | 474/474 | 104.93 | 6/6 | 6 |
| Full strength | 0/5/1 | 35264/35264 | 551/551 | 104.33 | 6/6 | 4 |

- Total frames: 2474; correct squares: 158336/158336; exact boards: 2474/2474.
- Misread: 0; refused: 0; turn errors: 0.
- Arabic explanations: 1185/1185; MultiPV: 1185/1185.
- Average latency: 105.04 ms, including test rendering and an extra recognition pass; vision alone averaged 10.57 ms.
- Deliberate blunders injected as side-branch candidate moves: 30/30 warned before the move. Safe moves incorrectly warned: 0/30.

Run:

```sh
python3 tests/extract_real_sprites.py
g++ -std=c++17 -O2 -DNDEBUG -DIS_64BIT -DNNUE_EMBEDDING_OFF -Isrc/core -Ithird_party/stockfish/src src/core/CDChessEngineCore.cpp src/core/CDBoardRecognizer.cpp src/core/CDAdaptiveVision.cpp src/core/CDMoveList.cpp src/core/CDPositionTracker.cpp src/core/CDExplainer.cpp src/core/CDStockfishWrapper.cpp tests/test_e2e.cpp /path/to/libstockfish.a -pthread -o /tmp/test_e2e
CHESSDAD_ROOT="$PWD" /tmp/test_e2e 99 6 60 100
```

The arguments are opponent (0–4, 99 for all, -1 for preview), games, milliseconds per move and maximum plies.
