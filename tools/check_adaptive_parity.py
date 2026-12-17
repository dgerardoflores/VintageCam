"""Compare the Swift adaptive cube with an independent linear-sRGB reference vector."""
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def expected():
    r, g, b = 0.25, 0.5, 0.75
    y = 0.2126*r + 0.7152*g + 0.0722*b
    sat = 1 + 0.25*(-0.08 - 0.05)
    shift = 0.25*(-0.004)*4*y*(1-y)
    return [y+(r-y)*sat+shift, y+(g-y)*sat, y+(b-y)*sat-shift]


def main():
    source = (ROOT / "VintageCam/Filters/Color/AdaptiveCube.swift").read_text()
    cube = source[source.index("enum AdaptiveCube {"):source.index("    static func apply(", source.index("enum AdaptiveCube {"))] + "}\n"
    harness = """
import Foundation
CUBE
var values = [Float]()
for b in 0...32 { for g in 0...32 { for r in 0...32 {
    values.append(Float(r)/32); values.append(Float(g)/32)
    values.append(Float(b)/32); values.append(1)
} } }
let data = values.withUnsafeBytes { Data($0) }
let result = AdaptiveCube.make(data, id: "originalVintage", luma: 0.1, warmth: 0.4)
let index = (8 + 33*16 + 33*33*24)*4
let out = result.withUnsafeBytes { raw in
    (0..<3).map { Double(raw.loadUnaligned(fromByteOffset: (index+$0)*4, as: Float.self)) }
}
print(String(data: try JSONSerialization.data(withJSONObject: out), encoding: .utf8)!)
""".replace("CUBE", cube)
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)
        (path / "main.swift").write_text(harness)
        subprocess.run(["swiftc", "-O", "-module-cache-path", str(path / "cache"), str(path / "main.swift"), "-o", str(path / "check")], check=True)
        actual = json.loads(subprocess.check_output([str(path / "check")]))
    error = max(abs(a-b) for a, b in zip(actual, expected()))
    if error > 1e-6:
        raise SystemExit(f"FAIL: Swift adaptive cube error {error}")
    print(f"PASS: Swift adaptive reference vector, max error {error:.8f}")


if __name__ == "__main__":
    main()
