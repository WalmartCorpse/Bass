import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
for app in ("bass-controlcenter", "bass-welcome"):
    sys.path.insert(0, str(ROOT / "packages" / app / "pysrc"))

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
