"""Exercise the same camera policies and countdown used by the iOS app."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
HARNESS = r"""
import Foundation

@main struct CameraControlChecks {
    @MainActor static func main() async {
        let all: [CameraFlash] = [.auto, .on, .off]
        precondition(CameraCapturePolicy.flash(.on, night: false, burst: false, supported: all) == .on)
        precondition(CameraCapturePolicy.flash(.auto, night: false, burst: false, supported: all) == .auto)
        precondition(CameraCapturePolicy.flash(.on, night: true, burst: false, supported: all) == .off)
        precondition(CameraCapturePolicy.flash(.on, night: false, burst: true, supported: all) == .off)
        precondition(CameraCapturePolicy.flash(.on, night: false, burst: false, supported: [.off]) == .off)
        precondition(CameraCapturePolicy.exposure(5, minimum: -2, maximum: 2) == 2)
        precondition(CameraCapturePolicy.exposure(-5, minimum: -2, maximum: 2) == -2)
        precondition(CameraCapturePolicy.exposure(0.5, minimum: -2, maximum: 2) == 0.5)
        precondition(CameraCapturePolicy.exposure(.nan, minimum: -2, maximum: 2) == 0)
        let back = CameraCapturePolicy.sensorPoint(CGPoint(x: 0.2, y: 0.7), front: false)
        let front = CameraCapturePolicy.sensorPoint(CGPoint(x: 0.2, y: 0.7), front: true)
        precondition(abs(back.x - 0.7) < 0.0001 && abs(back.y - 0.8) < 0.0001)
        precondition(abs(front.x - 0.7) < 0.0001 && abs(front.y - 0.2) < 0.0001)
        precondition(CameraCapturePolicy.sensorPoint(CGPoint(x: -1, y: 2), front: false) == CGPoint(x: 1, y: 1))
        for seconds in CameraCountdown.choices {
            var ticks: [Int] = []
            var waits = 0
            let ready = await CameraCountdown.run(seconds: seconds, tick: { ticks.append($0) }, sleep: { waits += 1 })
            precondition(ready && waits == seconds)
            precondition(ticks == (seconds == 0 ? [] : Array(stride(from: seconds, through: 1, by: -1))))
        }
        let invalid = await CameraCountdown.run(seconds: -1, tick: { _ in fatalError() }, sleep: {})
        precondition(!invalid)
        var cancelledTicks: [Int] = []
        let cancelled = await CameraCountdown.run(seconds: 3, tick: { cancelledTicks.append($0) },
                                                   sleep: { throw CancellationError() })
        precondition(!cancelled && cancelledTicks == [3])
        let task = Task { @MainActor in
            await CameraCountdown.run(seconds: 10, tick: { _ in fatalError() }, sleep: {})
        }
        task.cancel()
        let completed = await task.value
        precondition(!completed)
        print("PASS: flash, exposure, focus mapping, 0/3/10s countdown and cancellation")
    }
}
"""
with tempfile.TemporaryDirectory() as temporary:
    folder = Path(temporary)
    (folder / "Checks.swift").write_text(HARNESS)
    subprocess.run(["swiftc", "-parse-as-library", "-module-cache-path",
                    str(Path(tempfile.gettempdir()) / "vintagecam-swift-module-cache"), str(ROOT / "VintageCam/Camera/CameraTypes.swift"), str(folder / "Checks.swift"),
                    "-o", str(folder / "checks")], check=True)
    subprocess.run([str(folder / "checks")], check=True)
