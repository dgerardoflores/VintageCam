"""Run the actual Swift composition rules in isolation on macOS."""
from pathlib import Path
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "VintageCam/CompositionAssistant.swift").read_text()
rules = source[source.index("enum CompositionHint:"):source.index("// At most one Vision")]
tests = """
func check(_ box: CGRect, _ face: Bool = true, _ count: Int = 1,
           _ zoom: CGFloat = 1, _ choices: [CGFloat] = [1, 2, 3]) -> CompositionHint {
    CompositionRules.hint(bounds: box, isFace: face, faceCount: count, zoom: zoom, choices: choices)
}
precondition(check(CGRect(x: 0.05, y: 0.3, width: 0.2, height: 0.25)) == .moveLeft)
precondition(check(CGRect(x: 0.75, y: 0.3, width: 0.2, height: 0.25)) == .moveRight)
precondition(check(CGRect(x: 0.4, y: 0.8, width: 0.2, height: 0.18)) == .aimUp)
precondition(check(CGRect(x: 0.46, y: 0.45, width: 0.08, height: 0.12)) == .zoom(2))
precondition(check(CGRect(x: 0.46, y: 0.45, width: 0.08, height: 0.12), true, 1, 1, []) == .balanced)
precondition(check(CGRect(x: 0.3, y: 0.25, width: 0.4, height: 0.3)) == .balanced)
precondition(check(CGRect(x: 0.35, y: 0.4, width: 0.15, height: 0.12), true, 2) == .balanced)
precondition(check(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.15), false) == .moveLeft)
print("8 composition checks passed")
"""
with tempfile.TemporaryDirectory() as folder:
    path = Path(folder) / "main.swift"
    path.write_text("import Foundation\nimport CoreGraphics\n" + (Path(__file__).resolve().parents[1] / "VintageCam/Utilities/ZoomFormatting.swift").read_text() + rules + tests)
    subprocess.run(["swift", "-module-cache-path", str(Path(folder) / "cache"), str(path)], check=True)
