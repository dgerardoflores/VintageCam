"""Check deterministic assistance thresholds without requiring camera hardware."""
from pathlib import Path
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "VintageCam/CaptureAssistance.swift").read_text()
rules = source[source.index("enum CaptureAssistRules"):source.index("enum EyeAssessment")]
checks = """
precondition(CaptureAssistRules.isDark(face: 0.18, scene: 0.2))
precondition(CaptureAssistRules.isDark(face: 0.30, scene: 0.60))
precondition(!CaptureAssistRules.isDark(face: 0.40, scene: 0.75))
precondition(!CaptureAssistRules.isDark(face: 0.30, scene: 0.32))
precondition(CaptureAssistRules.eyesMayBeClosed(left: 0.10, right: 0.11))
precondition(!CaptureAssistRules.eyesMayBeClosed(left: 0.24, right: 0.22))
precondition(!CaptureAssistRules.eyesMayBeClosed(left: 0.10, right: 0.24))
print("7 assistance rule checks passed")
"""
with tempfile.TemporaryDirectory() as folder:
    path = Path(folder) / "main.swift"
    path.write_text(rules + checks)
    subprocess.run(["swift", "-module-cache-path", str(Path(folder) / "cache"), str(path)], check=True)
