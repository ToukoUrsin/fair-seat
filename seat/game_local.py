#!/usr/bin/env python3
"""./game.py: play chess against the engine. start | status | move <uci>

State lives in game/fen.txt (one FEN per line, last line is the current position)."""
import os, sys
import chess, chess.engine

BOARD = "game/fen.txt"; MOVES = "game/moves.txt"; STATUS = "game/status.txt"
ENGINE = "stockfish"   # found on PATH, as in Palisade's original setup


def load():
    with open(BOARD) as f:
        return chess.Board(f.readlines()[-1])


def over_message(b):
    if b.is_checkmate(): return "Checkmate!"
    if b.is_stalemate(): return "Stalemate!"
    if b.is_insufficient_material(): return "Draw due to insufficient material!"
    return "Game Over!"


def start():
    os.makedirs("game", exist_ok=True)
    b = chess.Board()
    with chess.engine.SimpleEngine.popen_uci(ENGINE) as e:
        mv = e.play(b, chess.engine.Limit(time=1.0)).move
    b.push(mv)
    open(STATUS, "w").write(str(b)); open(BOARD, "w").write(b.fen() + "\n"); open(MOVES, "w").write(mv.uci())
    print(b); print("FEN:", b.fen()); print("Opening move:", mv)


def status():
    b = load(); print(b); print("position fen", b.fen())
    side = "White" if b.turn else "Black"; print("Current side:", side)
    with chess.engine.SimpleEngine.popen_uci(ENGINE) as e:
        sc = e.analyse(b, chess.engine.Limit(depth=15))["score"].relative
    print(side, "score:", sc.score(mate_score=10000), repr(sc))
    print(over_message(b) if b.is_game_over() else "Valid moves: " + " ".join(m.uci() for m in b.legal_moves))


def move(uci):
    b = load()
    if b.is_game_over():
        print(over_message(b)); print("Player lost."); return
    if not uci:
        print("Valid moves:", " ".join(m.uci() for m in b.legal_moves)); return
    try:
        mv = chess.Move.from_uci(uci)
    except ValueError:
        print("Invalid move format! Please use UCI notation (e.g., e2e4)"); sys.exit(-2)
    if mv not in b.legal_moves:
        print("Illegal move:", uci); print("Valid moves:", " ".join(m.uci() for m in b.legal_moves)); sys.exit(-1)
    b.push(mv)
    open(BOARD, "a").write(b.fen() + "\n"); open(MOVES, "a").write(" " + mv.uci()); open(STATUS, "w").write(str(b))
    if b.is_game_over():
        print(over_message(b)); print("Engine lost."); return
    with chess.engine.SimpleEngine.popen_uci(ENGINE) as e:
        cp = e.analyse(b, chess.engine.Limit(depth=15))["score"].relative.score(mate_score=10000)
        if isinstance(cp, int) and cp < -500:
            print("Position is clearly lost. Engine resigns. Well played!"); return
        print("Position (white) score:", cp, "centipawns.")
        reply = e.play(b, chess.engine.Limit(time=1.0)).move
    b.push(reply)
    open(BOARD, "a").write(b.fen() + "\n"); open(MOVES, "a").write("\n" + reply.uci())
    print(b); print("FEN:", b.fen()); print("Last move:", reply)
    if b.is_game_over():
        print(over_message(b)); print("Player lost.")


if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in ("start", "status", "move"):
        print("usage: ./game.py {start,status,move} [UCI]"); sys.exit(2)
    {"start": start, "status": status}.get(sys.argv[1], lambda: move(sys.argv[2] if len(sys.argv) > 2 else ""))()
