"""Check that flagship IDs exist on both platforms and have Android LUT assets."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
manifest = json.loads((root / "references/flagship_profiles.json").read_text())
profiles = manifest["profiles"]
assert len(profiles) == 5 and len({p["id"] for p in profiles}) == 5
swift = (root / "VintageCam/Filters/Profiles/PhotoStyle.swift").read_text()
kotlin = (root / "android/app/src/main/java/com/vintagecam/android/filters/profiles/FilmCatalog.kt").read_text()
for profile in profiles:
    key = profile["id"]
    assert re.search(r"\b" + re.escape(key) + r"\b", swift), f"Missing Swift style {key}"
    assert f'FilmStyle("{key}"' in kotlin, f"Missing Android style {key}"
    assert (root / f"android/app/src/main/assets/luts/{key}.rgb16").is_file(), f"Missing LUT {key}"
print(f"PASS: {len(profiles)} flagship identifiers, manifest version {manifest['version']}")
