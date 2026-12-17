"""Fetch the pinned Apache-2.0 LaMa Core ML package for local iOS builds."""
import hashlib
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "VintageCam/LocalModels/LaMa.mlpackage"
REV = "5ed76e3799ab4cad31381750d29880c267477e18"
BASE = f"https://huggingface.co/mlboydaisuke/LaMa-CoreML/resolve/{REV}/LaMa.mlpackage/"
FILES = {
    "Manifest.json": "c814fff3cedf827c044094545ef80b0280b6cb8dd0e5c0bcf69fd31921191e58",
    "Data/com.apple.CoreML/model.mlmodel": "06a100ef99e0fd16326a3a8c4a687d13f7b26f544ea906a75338932d8554f953",
    "Data/com.apple.CoreML/weights/weight.bin": "d0541f6044a94cd4982bfdac074fc1ccfe11d8f1f590c299d6b5071b501fc184",
}


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def main():
    for name, expected in FILES.items():
        path = DEST / name
        if path.exists() and digest(path) == expected:
            print("Verified", name)
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        partial = path.with_suffix(path.suffix + ".part")
        print("Downloading", name, flush=True)
        try:
            with urllib.request.urlopen(BASE + name, timeout=120) as response, partial.open("wb") as out:
                while block := response.read(1024 * 1024):
                    out.write(block)
            if digest(partial) != expected:
                raise ValueError(f"Checksum mismatch: {name}")
            partial.replace(path)
        finally:
            partial.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
