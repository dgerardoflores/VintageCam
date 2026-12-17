"""Verify shared LUT assets and quantization without modifying the repository."""
import argparse
import math
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIZE = 33
COUNT = SIZE ** 3


def read_cube(path, channels, code):
    data = path.read_bytes()
    expected = COUNT * channels * struct.calcsize(code)
    if len(data) != expected:
        raise ValueError(f"{path.name}: {len(data)} bytes; expected {expected}")
    return list(struct.iter_unpack("<" + code * channels, data))


def sample(cube, rgb):
    """Trilinear interpolation, red fastest, linear RGB in [0, 1]."""
    coords = [max(0, min(1, v)) * (SIZE - 1) for v in rgb]
    base = [min(SIZE - 2, int(v)) for v in coords]
    frac = [v - b for v, b in zip(coords, base)]
    result = [0.0, 0.0, 0.0]
    for z in range(2):
        for y in range(2):
            for x in range(2):
                index = base[0] + x + SIZE * (base[1] + y) + SIZE**2 * (base[2] + z)
                weight = math.prod(f if bit else 1-f for bit, f in zip((x, y, z), frac))
                for c in range(3):
                    result[c] += cube[index][c] * weight
    return result


def check(root):
    reference = read_cube(root / "VintageCam/Filters/Resources/VintageReference.lut", 4, "f")
    assets = root / "android/app/src/main/assets/luts"
    for path in sorted(assets.glob("*.rgb16")):
        read_cube(path, 3, "H")
    android = read_cube(assets / "originalVintage.rgb16", 3, "H")
    if not all(math.isfinite(v) and 0 <= v <= 1 for row in reference for v in row[:3]):
        raise ValueError("Reference has non-finite or out-of-range values")
    quantized = [tuple(v / 65535 for v in row) for row in android]
    error = max(abs(a-b) for row, other in zip(reference, quantized) for a, b in zip(row[:3], other))
    if error > 0.5 / 65535 + 1e-7:
        raise ValueError(f"Original LUT quantization mismatch: {error:.8f}")
    patches = [(r/8, g/8, b/8) for r in range(9) for g in range(9) for b in range(9)]
    sampled = max(abs(a-b) for p in patches for a, b in zip(sample(reference, p), sample(quantized, p)))
    print(f"PASS: {len(list(assets.glob('*.rgb16')))} LUT assets; original max error {error:.8f}; "
          f"{len(patches)} interpolated patches max error {sampled:.8f}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=ROOT)
    check(parser.parse_args().root)
