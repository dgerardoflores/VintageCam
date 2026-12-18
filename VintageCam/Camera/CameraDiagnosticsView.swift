import SwiftUI

#if DEBUG
/// Explicitly launched via VINTAGECAM_CAMERA_TEST=1. Captures are discarded in memory.
@MainActor struct CameraDiagnosticsView: View {
    @StateObject private var model = CameraViewModel()
    @State private var lines: [String] = []
    @State private var result: Result<[Data], Error>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Pruebas de cámara").font(.headline)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced())
                }
            }.padding()
        }
        .task { await run() }
    }

    private func waitUntil(_ condition: () -> Bool, seconds: Int = 20) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition(), ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    private func record(_ name: String, _ passed: Bool) {
        lines.append("\(passed ? "PASS" : "FAIL") \(name)")
    }

    private func capture(_ flash: CameraFlash, burst: Bool = false) async -> Bool {
        result = nil
        model.lastFlashResolved = nil
        model.captureOptions(flash: flash, night: false)
        model.capture(burst: burst)
        guard await waitUntil({ result != nil }, seconds: 30), let result else { return false }
        if case .success(let frames) = result {
            return frames.count == (burst ? 3 : 1) && frames.allSatisfy { !$0.isEmpty }
        }
        return false
    }

    private func run() async {
        model.captureResult = { result = $0 }
        await model.start(recipe: EditRecipe(), adaptive: false)
        guard await waitUntil({ model.frame != nil }) else {
            record("inicio de cámara", false)
            finish()
            return
        }
        record("inicio de cámara", true)
        var ticks: [Int] = []
        let start = ContinuousClock.now
        let ready = await CameraCountdown.run(seconds: 3) { ticks.append($0) }
        let elapsed = start.duration(to: .now)
        record("temporizador 3s", ready && ticks == [3, 2, 1] && elapsed >= .seconds(3))
        record("captura sin flash", await capture(.off))
        let offResolved = await waitUntil({ model.lastFlashResolved != nil }, seconds: 3)
        record("flash apagado resuelto", offResolved && model.lastFlashResolved == false)
        if model.capabilities.flash.contains(.on) {
            record("captura con flash", await capture(.on))
            let resolved = await waitUntil({ model.lastFlashResolved != nil }, seconds: 3)
            record("flash activado por hardware", resolved && model.lastFlashResolved == true)
        } else { lines.append("SKIP flash no disponible") }
        if model.capabilities.flash.contains(.auto) {
            record("captura flash automático", await capture(.auto))
        } else { lines.append("SKIP flash automático no disponible") }
        model.captureOptions(flash: .off, night: false)
        record("ráfaga de tres", await capture(.off, burst: true))
        let minimum = model.minZoom
        let maximum = model.maxZoom
        model.setZoom(maximum)
        try? await Task.sleep(for: .seconds(1))
        record("zoom máximo", abs(model.zoom - maximum) < 0.05)
        model.setZoom(minimum)
        try? await Task.sleep(for: .seconds(1))
        record("zoom mínimo", abs(model.zoom - minimum) < 0.05)
        model.setZoom(1)
        model.exposure(0.5)
        model.focus(CGPoint(x: 0.5, y: 0.5))
        if model.capabilities.canLock {
            model.lockFocus()
            record("bloqueo AE/AF", await waitUntil({ model.locked }, seconds: 5))
            model.focus(CGPoint(x: 0.5, y: 0.5))
            record("desbloqueo AE/AF", await waitUntil({ !model.locked }, seconds: 5))
        } else { lines.append("SKIP bloqueo AE/AF no disponible") }
        model.exposure(0)
        finish()
    }

    private func finish() {
        model.stop()
        lines.append("FIN")
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("camera-diagnostics.json")
        if let data = try? JSONSerialization.data(withJSONObject: lines) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
#endif
