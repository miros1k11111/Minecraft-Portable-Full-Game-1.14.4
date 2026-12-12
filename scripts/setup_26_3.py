#!/usr/bin/env python3
"""Cross-platform builder wrapper for Minecraft Portable 26.3."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from setup_1_16_5 import main

if __name__ == "__main__":
    raise SystemExit(main(["--version", "26.3", *sys.argv[1:]]))
