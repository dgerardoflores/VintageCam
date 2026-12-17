"""Validate the actual capture sharpness metric with synthetic images on macOS."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
test = """
import Foundation
let w = 128, h = 128
let sharp: [UInt8] = (0..<(w*h)).map { UInt8(($0 % w / 16) % 2 == 0 ? 40 : 210) }
var blurred = sharp
for _ in 0..<12 {
    let old = blurred
    for y in 0..<h {
        for x in 1..<(w-1) {
            let i = y*w+x
            blurred[i] = UInt8((Int(old[i-1]) + 2*Int(old[i]) + Int(old[i+1])) / 4)
        }
    }
}
let a = CaptureSharpness.measure(sharp, width: w, height: h)
let b = CaptureSharpness.measure(blurred, width: w, height: h)
let c = CaptureSharpness.measure(Array(repeating: 128, count: w*h), width: w, height: h)
precondition(a.verdict == .acceptable)
precondition(b.verdict == .likelyBlurred)
precondition(c.verdict == .inconclusive)
precondition(a.ratio > b.ratio)
print("4 sharpness checks passed", a.ratio, b.ratio)
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    (path / "main.swift").write_text(test)
    subprocess.run(["swiftc", "-module-cache-path", str(path / "cache"),
                    str(root / "VintageCam/CaptureSharpness.swift"), str(path / "main.swift"),
                    "-o", str(path / "test")], check=True)
    subprocess.run([str(path / "test")], check=True)
