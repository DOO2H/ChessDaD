#!/usr/bin/env python3
"""
Generates realistic 2D chessboard screenshots (mobile phone portrait 390x844 layout with UI chrome
around the board + last-move square highlights) across 3 themes and both orientations.
Saves raw PPM (P6) images + manifest.txt for the C++ ChessDaD test_suite.
"""
import os, random
from PIL import Image, ImageDraw

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "rendered")
os.makedirs(OUT_DIR, exist_ok=True)

THEMES = {
    "wood":  {"light": (240, 217, 181), "dark": (181, 136, 99),  "bg": (34, 28, 24),   "hi_l": (246, 246, 105), "hi_d": (186, 202, 68)},
    "green": {"light": (238, 238, 210), "dark": (118, 150, 86),  "bg": (28, 32, 30),   "hi_l": (246, 246, 120), "hi_d": (187, 203, 68)},
    "slate": {"light": (222, 227, 230), "dark": (120, 145, 168), "bg": (20, 26, 36),   "hi_l": (215, 228, 130), "hi_d": (150, 178, 108)},
}

START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

# Diverse real legal chess positions (opening, middlegame, tactical, endgame, promotions, castled)
TEST_FENS = [
    "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1",
    "rnbqkbnr/pp1ppppp/8/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 1 2",
    "r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq - 3 3",
    "r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/3P1N2/PPP2PPP/RNBQ1RK1 b kq - 0 5",
    "r2qkb1r/pp2pppp/2np1n2/8/3NP1b1/2N5/PPP2PPP/R1BQKB1R w KQkq - 1 6",
    "r1bq1rk1/ppp2ppp/2np1n2/2b1p3/2B1P3/2NP1N2/PPP2PPP/R1BQ1RK1 w - - 2 7",
    "r2q1rk1/pp1nbppp/2p1pn2/3p4/2PP4/2N1PN2/PP2BPPP/R1BQ1RK1 w - - 4 8",
    "r1b2rk1/pp2bppp/1qn1pn2/3p4/2PP4/2N1PN2/PPQ1BPPP/R1B2RK1 w - - 6 9",
    "2r2rk1/pp1qbppp/2n1pn2/3p4/3P4/2NBPN2/PPQ2PPP/R4RK1 w - - 4 12",
    "r4rk1/ppp2ppp/2n5/3q4/3P4/2P2N2/PP3PPP/R2Q1RK1 w - - 0 13",
    "3r2k1/pp3ppp/2p5/4n3/4P3/2N2P2/PP4PP/3R2K1 w - - 0 22",
    "8/5pk1/6p1/3p3p/3P3P/5PP1/5K2/8 w - - 0 38",
    "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3",
    "rnbqkb1r/pp2pppp/3p1n2/8/3NP3/8/PPP2PPP/RNBQKB1R w KQkq - 0 5",
    "r1bq1rk1/pp2bppp/2n1pn2/2pp4/3P4/2PBPN2/PP1N1PPP/R1BQ1RK1 w - - 4 8",
    "r2qk2r/ppp2ppp/2n1bn2/2bpp3/4P3/2NP1N2/PPP1BPPP/R1BQ1RK1 w kq - 2 7",
    "2kr3r/ppp1qppp/2n1bn2/3p4/3P4/2N1PN2/PPQ1BPPP/R4RK1 w - - 6 11",
    "r3k2r/pppq1ppp/2npbn2/2b1p3/2B1P3/2NP1N2/PPPQ1PPP/R3K2R w KQkq - 6 8",
    "6k1/5ppp/8/8/8/8/5PPP/4R1K1 w - - 0 30",
    "4r1k1/pp3ppp/2p5/8/2B5/5N2/PPP2PPP/4R1K1 w - - 0 20",
]

def draw_piece(draw, piece, cx, cy, s):
    is_white = piece.isupper()
    fill = (250, 250, 245) if is_white else (32, 34, 40)
    outline = (30, 30, 35) if is_white else (215, 220, 230)
    pt = piece.upper()
    r = s * 0.34
    if pt == "P":
        draw.ellipse([cx - r*0.55, cy - r*0.85, cx + r*0.55, cy - r*0.05], fill=fill, outline=outline, width=2)
        draw.polygon([(cx - r*0.72, cy + r*0.88), (cx + r*0.72, cy + r*0.88), (cx + r*0.32, cy - r*0.08), (cx - r*0.32, cy - r*0.08)], fill=fill, outline=outline)
    elif pt == "R":
        draw.rectangle([cx - r*0.72, cy + r*0.52, cx + r*0.72, cy + r*0.88], fill=fill, outline=outline, width=2)
        draw.rectangle([cx - r*0.52, cy - r*0.38, cx + r*0.52, cy + r*0.52], fill=fill, outline=outline, width=2)
        draw.rectangle([cx - r*0.72, cy - r*0.85, cx + r*0.72, cy - r*0.38], fill=fill, outline=outline, width=2)
        # crenellations
        draw.rectangle([cx - r*0.32, cy - r*0.85, cx - r*0.08, cy - r*0.58], fill=outline)
        draw.rectangle([cx + r*0.08, cy - r*0.85, cx + r*0.32, cy - r*0.58], fill=outline)
    elif pt == "N":
        pts = [
            (cx - r*0.72, cy + r*0.88), (cx + r*0.72, cy + r*0.88),
            (cx + r*0.52, cy - r*0.18), (cx + r*0.25, cy - r*0.85),
            (cx - r*0.20, cy - r*0.72), (cx - r*0.78, cy - r*0.18),
            (cx - r*0.45, cy + r*0.15), (cx - r*0.18, cy + r*0.02),
            (cx - r*0.52, cy + r*0.55)
        ]
        draw.polygon(pts, fill=fill, outline=outline)
        draw.ellipse([cx - r*0.28, cy - r*0.46, cx - r*0.10, cy - r*0.28], fill=outline)
    elif pt == "B":
        draw.ellipse([cx - r*0.22, cy - r*0.95, cx + r*0.22, cy - r*0.55], fill=fill, outline=outline, width=2)
        draw.polygon([(cx, cy - r*0.62), (cx + r*0.62, cy + r*0.25), (cx + r*0.75, cy + r*0.88), (cx - r*0.75, cy + r*0.88), (cx - r*0.62, cy + r*0.25)], fill=fill, outline=outline)
        draw.line([(cx - r*0.32, cy - r*0.12), (cx + r*0.32, cy + r*0.32)], fill=outline, width=2)
    elif pt == "Q":
        pts = [
            (cx - r*0.75, cy + r*0.88), (cx + r*0.75, cy + r*0.88),
            (cx + r*0.88, cy - r*0.55), (cx + r*0.35, cy + r*0.05),
            (cx, cy - r*0.85), (cx - r*0.35, cy + r*0.05),
            (cx - r*0.88, cy - r*0.55)
        ]
        draw.polygon(pts, fill=fill, outline=outline)
        for px, py in [(cx - r*0.82, cy - r*0.62), (cx, cy - r*0.90), (cx + r*0.82, cy - r*0.62)]:
            draw.ellipse([px - 3, py - 3, px + 3, py + 3], fill=fill, outline=outline, width=1)
    elif pt == "K":
        draw.rectangle([cx - r*0.14, cy - r*0.98, cx + r*0.14, cy - r*0.42], fill=fill, outline=outline, width=2)
        draw.rectangle([cx - r*0.42, cy - r*0.78, cx + r*0.42, cy - r*0.58], fill=fill, outline=outline, width=2)
        draw.ellipse([cx - r*0.72, cy - r*0.38, cx + r*0.72, cy + r*0.55], fill=fill, outline=outline, width=2)
        draw.rectangle([cx - r*0.72, cy + r*0.45, cx + r*0.72, cy + r*0.88], fill=fill, outline=outline, width=2)

def parse_fen_grid(fen):
    placement = fen.split()[0]
    grid = {}
    rank, file = 7, 0
    for ch in placement:
        if ch == "/":
            rank -= 1; file = 0
        elif ch.isdigit():
            file += int(ch)
        else:
            grid[(file, rank)] = ch
            file += 1
    return grid

def render_phone_screenshot(fen, theme_name, white_at_bottom, path, highlight_sq=None):
    W, H = 390, 844
    board_sz = 368 # 46px per square
    bx = (W - board_sz) // 2
    by = 230
    sq = board_sz // 8
    th = THEMES[theme_name]
    img = Image.new("RGB", (W, H), th["bg"])
    draw = ImageDraw.Draw(img)

    # Mock top & bottom iOS app chrome (status bar, opponent bar, player bar, buttons)
    draw.rectangle([16, 150, W - 16, 205], fill=(45, 50, 58))
    draw.rectangle([16, by + board_sz + 24, W - 16, by + board_sz + 82], fill=(45, 50, 58))
    draw.rectangle([bx - 3, by - 3, bx + board_sz + 3, by + board_sz + 3], outline=(90, 95, 105), width=3)

    grid = parse_fen_grid(fen)
    for r in range(8):
        for f in range(8):
            col = f if white_at_bottom else (7 - f)
            row = (7 - r) if white_at_bottom else r
            x0 = bx + col * sq
            y0 = by + row * sq
            is_light = ((f + r) & 1) == 1
            if highlight_sq and (f, r) in highlight_sq:
                color = th["hi_l"] if is_light else th["hi_d"]
            else:
                color = th["light"] if is_light else th["dark"]
            draw.rectangle([x0, y0, x0 + sq - 1, y0 + sq - 1], fill=color)
            if (f, r) in grid:
                draw_piece(draw, grid[(f, r)], x0 + sq / 2.0, y0 + sq / 2.0, sq)

    img.save(path, format="PPM")
    return bx, by, board_sz

manifest_lines = []
rng = random.Random(42)
for theme in THEMES:
    for wab in (True, False):
        orient = "white" if wab else "black"
        cal_path = os.path.join(OUT_DIR, f"cal_{theme}_{orient}.ppm")
        bx, by, bsz = render_phone_screenshot(START_FEN, theme, wab, cal_path)
        manifest_lines.append(f"CAL|{theme}|{1 if wab else 0}|{bx}|{by}|{bsz}|{cal_path}|{START_FEN}")
        for idx, fen in enumerate(TEST_FENS[:10]):
            # Add occasional last-move square highlights to simulate real game frames
            hi = None
            if idx % 2 == 1:
                hi = [(rng.randint(0, 7), rng.randint(0, 7)), (rng.randint(0, 7), rng.randint(0, 7))]
            p_path = os.path.join(OUT_DIR, f"pos_{theme}_{orient}_{idx}.ppm")
            bx, by, bsz = render_phone_screenshot(fen, theme, wab, p_path, highlight_sq=hi)
            manifest_lines.append(f"POS|{theme}|{1 if wab else 0}|{bx}|{by}|{bsz}|{p_path}|{fen}")

with open(os.path.join(OUT_DIR, "manifest.txt"), "w") as f:
    f.write("\n".join(manifest_lines) + "\n")

print(f"Generated {len(manifest_lines)} board screenshots in {OUT_DIR}")
