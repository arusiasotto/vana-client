"""Copies vanagear's scoring engine into vc-vanatrust, which runs it in its own Lua VM (its own heap and time budget).

vc-vanagear is the source: edit the files there, then run this. --check exits 1 when a copy differs.
"""

import filecmp
import shutil
import sys
from pathlib import Path

MODS = Path(__file__).resolve().parents[1] / "assets" / "mods"
SRC, DST = MODS / "vc-vanagear", MODS / "vc-vanatrust"

FILES = [
    "src/build/lru.lua",
    "src/build/pick.lua",
    "src/build/server.lua",
    "src/build/stats.lua",
    "src/vg/data.lua",
    "src/vg/lists.lua",
    "src/vg/pieces.lua",
    "src/vg/plan.lua",
    "src/vg/roles.lua",
    "src/vg/score.lua",
    "src/vg/wsguide.lua",
]


def shared():
    out = list(FILES)
    out += [str(p.relative_to(SRC)) for p in sorted((SRC / "data").rglob("*.lua"))]
    return out


def main():
    check = "--check" in sys.argv
    stale = []
    for rel in shared():
        src, dst = SRC / rel, DST / rel
        if dst.exists() and filecmp.cmp(src, dst, shallow=False):
            continue
        stale.append(rel)
        if not check:
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, dst)
    for rel in stale:
        print(("differs: " if check else "copied: ") + rel)
    if check and stale:
        sys.exit(1)


if __name__ == "__main__":
    main()
