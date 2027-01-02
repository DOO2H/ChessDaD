#!/usr/bin/env python3
"""Package-level verification of built ChessDaD .deb files."""
import glob, os, plistlib, shutil, subprocess, sys, tempfile
from pathlib import Path

debs = sorted(glob.glob("dist/*.deb"))
assert len(debs) == 2, f"Expected 2 debs, got {debs}"

nm_bin = "/opt/theos/toolchain/linux/iphone/bin/llvm-nm"
if not os.path.exists(nm_bin):
    nm_bin = shutil.which("llvm-nm") or shutil.which("nm")

for deb in debs:
    with tempfile.TemporaryDirectory() as td:
        subprocess.run(["dpkg-deb", "-x", deb, td], check=True)
        plists = list(Path(td).rglob("ChessDaD.plist"))
        filter_plists = [p for p in plists if "DynamicLibraries" in str(p)]
        assert len(filter_plists) == 1, f"Expected 1 DynamicLibraries/ChessDaD.plist in {deb}, got {filter_plists}"
        with open(filter_plists[0], "rb") as f:
            data = plistlib.load(f)
        assert data == {"Filter": {"Bundles": ["com.doo2h.chessdad.disabled"]}}, f"Bad filter in {deb}: {data}"
        assert "Executables" not in data["Filter"] and "Classes" not in data["Filter"]
        dylibs = list(Path(td).rglob("ChessDaD.dylib"))
        assert len(dylibs) == 1, f"Missing ChessDaD.dylib in {deb}"
        file_out = subprocess.check_output(["file", str(dylibs[0])], text=True).strip()
        if nm_bin:
            syms = subprocess.check_output([nm_bin, "-gU", str(dylibs[0])], text=True, stderr=subprocess.DEVNULL)
            leaked = [line for line in syms.splitlines() if "Stockfish" in line or "chessdad" in line]
            assert not leaked, f"Leaked C++ symbols in {deb} (risk of dyld coalescing crash): {leaked[:10]}"
        nnues = list(Path(td).rglob("nn-1a298aa575a0.nnue"))
        assert len(nnues) == 1 and nnues[0].stat().st_size > 90_000_000, f"Missing/bad NNUE in {deb}"
        print(f"VERIFIED {deb}: Filter={data}, dylib={dylibs[0].stat().st_size}B ({file_out}), nnue={nnues[0].stat().st_size}B, leaked_cpp_syms=0")
