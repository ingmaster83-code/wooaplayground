import os, sys
sys.path.insert(0, os.path.dirname(__file__))
import fetch_playgrounds as f
if not (f.RAW / "safety.json").exists():
    f.fetch_all(f.SF, "safety", keep=lambda it: {k: it.get(k) for k in f.SF_KEEP})
print("safety 완료")
