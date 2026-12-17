import CoreMotion
import SwiftUI
import UIKit

// Motion updates are scoped to the level overlay while the camera is visible.
@MainActor private final class CameraLevelMotion: ObservableObject {
    @Published var angle: Double = 0
    @Published var flat = false
    @Published var bubble = CGPoint.zero
    @Published var available = true
    private let motion = CMMotionManager()

    func start() {
        guard motion.isDeviceMotionAvailable else { available = false; return }
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 20.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
            guard let gravity = sample?.gravity else { return }
            Task { @MainActor in self?.update(gravity) }
        }
    }

    private func update(_ gravity: CMAcceleration) {
        let orientation = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?.interfaceOrientation
        var x = gravity.x, y = -gravity.y
        switch orientation {
        case .landscapeLeft: (x, y) = (-gravity.y, -gravity.x)
        case .landscapeRight: (x, y) = (gravity.y, gravity.x)
        case .portraitUpsideDown: (x, y) = (-gravity.x, gravity.y)
        default: break
        }
        let isFlat = abs(gravity.z) > (flat ? 0.80 : 0.86)
        var degrees = -atan2(x, y) * 180 / .pi
        // A horizon line is equivalent after a half turn.
        while degrees > 90 { degrees -= 180 }
        while degrees < -90 { degrees += 180 }
        if flat != isFlat { flat = isFlat }
        if abs(degrees - angle) >= 0.25 && !isFlat { angle = degrees }
        let next = CGPoint(x: x, y: y)
        if abs(next.x - bubble.x) > 0.005 || abs(next.y - bubble.y) > 0.005 { bubble = next }
    }

    func stop() { motion.stopDeviceMotionUpdates() }
}

struct CameraLevelOverlay: View {
    @StateObject private var motion = CameraLevelMotion()
    @Environment(\.scenePhase) private var phase

    private var isLevel: Bool {
        motion.flat ? hypot(motion.bubble.x, motion.bubble.y) < 0.035 : abs(motion.angle) < 2
    }

    private func crosshair(_ color: Color) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: 10))
            path.addLine(to: CGPoint(x: 20, y: 10))
            path.move(to: CGPoint(x: 10, y: 0))
            path.addLine(to: CGPoint(x: 10, y: 20))
        }
        .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        .frame(width: 20, height: 20)
    }

    var body: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                if motion.available && motion.flat {
                    // Two crosses coincide when the phone is parallel to the ground.
                    crosshair(.white.opacity(0.85))
                    crosshair(isLevel ? .yellow : .white)
                        .offset(x: motion.bubble.x * 65, y: motion.bubble.y * 65)
                } else if motion.available && abs(motion.angle) < 25 {
                    // The fixed reference stays horizontal while the horizon follows gravity.
                    HStack(spacing: 32) {
                        Capsule().fill(.white.opacity(0.55)).frame(width: 22, height: 1)
                        Capsule().fill(.white.opacity(0.55)).frame(width: 22, height: 1)
                    }
                    HStack(spacing: 24) {
                        Capsule().fill(isLevel ? .yellow : .white).frame(width: 35, height: 2)
                        Capsule().fill(isLevel ? .yellow : .white).frame(width: 35, height: 2)
                    }
                    .rotationEffect(.degrees(motion.angle))
                }
            }
            .shadow(color: .black.opacity(0.65), radius: 2, x: 0, y: 1)
            .position(center)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Nivel de cámara")
        .accessibilityValue(isLevel ? "Nivelado" : motion.flat ? "Vista desde arriba" : "\(Int(abs(motion.angle).rounded())) grados")
        .onAppear { if phase == .active { motion.start() } }
        .onDisappear { motion.stop() }
        .onChange(of: phase) { _, next in
            if next == .active { motion.start() } else { motion.stop() }
        }
    }
}
