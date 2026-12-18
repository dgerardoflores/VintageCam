"""Check shared style identifiers, labels, LUT presence and aspect ratio contracts."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    swift = (ROOT / "VintageCam/Filters/Profiles/PhotoStyle.swift").read_text()
    kotlin = (ROOT / "android/app/src/main/java/com/vintagecam/android/filters/profiles/FilmCatalog.kt").read_text()
    cases = re.findall(r"^\s*case ([\w, ]+)$", swift.split("var id:")[0], re.M)
    ios = {name.strip() for line in cases for name in line.split(",")}
    android = dict(re.findall(r'FilmStyle\("([^"]+)", "([^"]+)"', kotlin))
    names = dict(re.findall(r'case \.(\w+): return "([^"]+)"', swift.split("var description:")[0]))
    if ios != set(android):
        raise SystemExit(f"Style mismatch: iOS only {ios-set(android)}, Android only {set(android)-ios}")
    for style, name in android.items():
        if names.get(style) != name:
            raise SystemExit(f"Label mismatch for {style}: {names.get(style)} / {name}")
        if style != "unfiltered":
            path = ROOT / f"android/app/src/main/assets/luts/{style}.rgb16"
            if not path.is_file() or path.stat().st_size != 33**3 * 3 * 2:
                raise SystemExit(f"Missing or invalid LUT: {style}")
    swift_ratios = (ROOT / "VintageCam/VintageCrop.swift").read_text()
    android_ratios = (ROOT / "android/app/src/main/java/com/vintagecam/android/EditorViewModel.kt").read_text()
    for label in ("Original", "4:5", "1:1", "9:16"):
        if f'"{label}"' not in swift_ratios or f'"{label}"' not in android_ratios:
            raise SystemExit(f"Missing aspect ratio: {label}")
    print(f"PASS: {len(ios)} shared style IDs and labels, LUT assets and 4 aspect ratio labels")


if __name__ == "__main__":
    main()
