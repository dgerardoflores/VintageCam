"""Check the actual zoom quality classification on macOS."""
from pathlib import Path
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "VintageCam/Camera/CameraTypes.swift").read_text()
rules = source[source.index("enum ZoomQuality:"):source.index("struct CaptureCapabilities:")]
checks = """
let info = ZoomQualityInfo(native: [0.5, 1, 2, 5], upscale: 2)
precondition(info.quality(at: 0.5) == .native)
precondition(info.quality(at: 1.5) == .standard)
precondition(info.quality(at: 2) == .native)
precondition(info.quality(at: 3) == .digital)
precondition(info.quality(at: 5) == .native)
precondition(ZoomQualityInfo().quality(at: 1) == .unknown)
precondition(info.quality(at: .nan) == .unknown)
precondition(CameraZoomPolicy.maximum(hardware: 20, video: false) == 10)
precondition(CameraZoomPolicy.maximum(hardware: 20, video: true) == 6)
precondition(CameraZoomPolicy.maximum(hardware: 4, video: false) == 4)
precondition(CameraZoomPolicy.maximum(hardware: 3, video: true) == 3)
print("11 zoom quality and limit checks passed")
"""
with tempfile.TemporaryDirectory() as folder:
    path = Path(folder) / "main.swift"
    # The extracted types are private, so checks share their file.
    path.write_text("import Foundation\n" + rules + checks.replace("let info =", "private let info ="))
    subprocess.run(["swift", "-module-cache-path", str(Path(folder) / "cache"), str(path)], check=True)
