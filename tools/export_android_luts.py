"""Generate Android RGB16 linear-sRGB LUT assets from the iOS film definitions."""
from pathlib import Path
import os
import struct
import subprocess
import tempfile

root = Path(os.environ.get("VINTAGECAM_ROOT", Path(__file__).resolve().parent.parent))
ios = root / "VintageCam"
out = root / "android/app/src/main/assets/luts"
out.mkdir(parents=True, exist_ok=True)
photo = (ios / "Filters/Profiles/PhotoStyle.swift").read_text()
style = photo[photo.index("enum PhotoStyle:"):].replace("Identifiable, Codable, Sendable", "Identifiable, Codable, Sendable")
film = (ios / "Filters/Profiles/FilmEmulsion.swift").read_text().replace("import CoreImage", "import Foundation")
film = film[:film.index("    static func apply(")] + """
    static func export(_ style: PhotoStyle) -> Data? {
        guard let s = stock(style) else { return nil }
        let n = 33
        let values = (0..<n).map { encode(Double($0)/Double(n-1)) }
        var rgba = [Float]()
        rgba.reserveCapacity(n*n*n*4)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let c = develop(rgb(values[r], values[g], values[b]), s)
            rgba.append(linear(c.r)); rgba.append(linear(c.g)); rgba.append(linear(c.b)); rgba.append(1)
        } } }
        return rgba.withUnsafeBytes { Data($0) }
    }
}
"""
metal = (ios / "Filters/Profiles/Polaroid600Look.swift").read_text()
polaroid = metal[metal.index("enum Polaroid600Look"):]
polaroid = polaroid[:polaroid.index("    static func apply(")].replace("private enum", "enum")
polaroid += "    static func export() -> Data { cube }\n}\n"
main = """
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for style in PhotoStyle.allCases {
    let data: Data?
    switch style {
    case .originalVintage: continue
    case .polaroid600: data = Polaroid600Look.export()
    case .unfiltered: continue
    default: data = FilmEmulsion.export(style)
    }
    guard let data else { continue }
    try data.write(to: destination.appendingPathComponent(style.rawValue + ".f32"))
}
"""
with tempfile.TemporaryDirectory() as tmp:
    file = Path(tmp) / "main.swift"
    file.write_text("import Foundation\n" + style + "\n" + film + "\n" + polaroid + "\n" + main)
    subprocess.run(["swiftc", "-O", "-module-cache-path", str(Path(tmp)/"cache"), str(file), "-o", str(Path(tmp)/"export")], check=True)
    subprocess.run([str(Path(tmp)/"export"), str(out)], check=True)
for file in out.glob("*.f32"):
    data = file.read_bytes()
    values = struct.unpack("<" + "f" * (len(data)//4), data)
    file.with_suffix(".rgb16").write_bytes(b"".join(
        struct.pack("<H", round(max(0, min(1, value))*65535))
        for i, value in enumerate(values) if i % 4 != 3))
    file.unlink()
reference = (ios / "Filters/Resources/VintageReference.lut").read_bytes()
values = struct.unpack("<" + "f" * (len(reference)//4), reference)
(out / "originalVintage.rgb16").write_bytes(b"".join(
    struct.pack("<H", round(max(0, min(1, value))*65535))
    for i, value in enumerate(values) if i % 4 != 3))
print("Exported", len(list(out.glob("*.rgb16"))), "LUTs")
