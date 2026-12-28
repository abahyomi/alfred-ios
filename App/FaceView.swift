import AlfredCore
import SwiftUI

/// La cara de Alfred, un mayordomo con bigote y pajarita. Se dibuja sobre 200 × 200 puntos y se adapta al hueco.
struct FaceView: View {
    enum Mode { case resting, listening, thinking, speaking }

    let mode: Mode
    let mouth: MouthShape

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBlinking = false

    var body: some View {
        GeometryReader { space in
            let scale = min(space.size.width, space.size.height) / 200
            drawing
                .frame(width: 200, height: 200)
                .scaleEffect(scale)
                .frame(width: space.size.width, height: space.size.height)
        }
        .contentShape(Rectangle())
        .animation(.spring(duration: 0.35), value: mode)
        .task { await blink() }
        .accessibilityElement()
        .accessibilityIdentifier("cara")
        .accessibilityLabel("Cara de Alfred")
        .accessibilityValue(description)
        .accessibilityAddTraits(.isButton)
    }

    private var drawing: some View {
        ZStack {
            if mode == .listening { SoundWaves(isMoving: !reduceMotion) }
            BowTie()
                .fill(Color(red: 0.80, green: 0.16, blue: 0.24))
                .frame(width: 62, height: 28)
                .offset(y: 82)
            head
                .rotationEffect(.degrees(mode == .listening ? -4 : 0), anchor: .bottom)
                .offset(y: mode == .resting ? 3 : 0)
        }
        .saturation(mode == .resting ? 0.25 : 1)
        .opacity(mode == .resting ? 0.75 : 1)
    }

    private var head: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 52)
                .fill(LinearGradient(
                    colors: [Color(red: 0.33, green: 0.62, blue: 1), Color(red: 0.11, green: 0.31, blue: 0.85)],
                    startPoint: .top, endPoint: .bottom))
                .frame(width: 144, height: 148)
            HStack(spacing: 30) {
                eye
                eye
            }
            .offset(y: -20)
            HStack(spacing: 34) {
                eyebrow.rotationEffect(.degrees(mode == .thinking ? -14 : -5))
                eyebrow.rotationEffect(.degrees(mode == .thinking ? -4 : 5))
            }
            .offset(y: browHeight)
            mouthDrawing
                .offset(y: 42)
            Moustache()
                .fill(Color(red: 0.08, green: 0.12, blue: 0.28))
                .frame(width: 74, height: 20)
                .offset(y: 20)
        }
        .offset(y: -8)
    }

    private var eyebrow: some View {
        Capsule()
            .fill(Color(red: 0.08, green: 0.12, blue: 0.28))
            .frame(width: 28, height: 6)
    }

    private var browHeight: CGFloat {
        switch mode {
        case .resting: -42
        case .speaking: -50
        case .listening, .thinking: -55
        }
    }

    @ViewBuilder
    private var eye: some View {
        if mode == .resting {
            ClosedEye()
                .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .frame(width: 30, height: 9)
                .frame(width: 34, height: 40)
        } else {
            Ellipse()
                .fill(.white)
                .overlay {
                    Circle()
                        .fill(Color(red: 0.08, green: 0.12, blue: 0.28))
                        .overlay(alignment: .topTrailing) {
                            Circle().fill(.white).frame(width: 5, height: 5).padding(3)
                        }
                        .frame(width: 18, height: 18)
                        .offset(x: mode == .thinking ? 5 : 0, y: mode == .thinking ? -8 : 0)
                }
                .frame(width: 34, height: mode == .listening ? 42 : 36)
                .scaleEffect(y: isBlinking ? 0.08 : 1)
                .frame(width: 34, height: 40)
        }
    }

    private var mouthDrawing: some View {
        let size = mouthSize
        return Capsule()
            .fill(Color(red: 0.36, green: 0.05, blue: 0.12))
            .overlay(alignment: .bottom) {
                Ellipse()
                    .fill(Color(red: 0.95, green: 0.42, blue: 0.47))
                    .frame(width: size.width * 0.6, height: size.height * 0.45)
            }
            .clipShape(Capsule())
            .frame(width: size.width, height: size.height)
            .animation(.easeOut(duration: 0.08), value: mouth)
    }

    private var mouthSize: CGSize {
        guard mode == .speaking else {
            return mode == .listening ? CGSize(width: 16, height: 10) : CGSize(width: 26, height: 5)
        }
        return switch mouth {
        case .closed: CGSize(width: 28, height: 5)
        case .a: CGSize(width: 34, height: 28)
        case .e: CGSize(width: 38, height: 17)
        case .i: CGSize(width: 40, height: 10)
        case .o: CGSize(width: 24, height: 25)
        case .u: CGSize(width: 16, height: 15)
        }
    }

    private var description: String {
        switch mode {
        case .resting: "En reposo"
        case .listening: "Escuchando"
        case .thinking: "Pensando"
        case .speaking: "Hablando"
        }
    }

    private func blink() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(.random(in: 2.5...5)))
            withAnimation(.easeIn(duration: 0.07)) { isBlinking = true }
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.easeOut(duration: 0.1)) { isBlinking = false }
        }
    }
}

/// Ondas que salen de la cabeza mientras escucha.
private struct SoundWaves: View {
    let isMoving: Bool
    @State private var isExpanded = false

    var body: some View {
        ZStack {
            ForEach(0..<2) { index in
                RoundedRectangle(cornerRadius: 58)
                    .stroke(Color.red, lineWidth: 4)
                    .frame(width: 154, height: 158)
                    .scaleEffect(isExpanded ? 1.24 : 1)
                    .opacity(isExpanded ? 0 : 0.7)
                    .animation(isMoving
                        ? .easeOut(duration: 1.6).repeatForever(autoreverses: false).delay(Double(index) * 0.8)
                        : nil, value: isExpanded)
            }
        }
        .offset(y: -8)
        .onAppear { isExpanded = isMoving }
    }
}

private struct ClosedEye: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                              control: CGPoint(x: rect.midX, y: rect.maxY * 2))
        }
    }
}

private struct Moustache: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        return Path { path in
            path.move(to: point(0.5, 0.25))
            path.addCurve(to: point(1, 0.2), control1: point(0.68, -0.25), control2: point(0.84, 0.75))
            path.addCurve(to: point(0.5, 0.65), control1: point(0.94, 1.15), control2: point(0.66, 1.2))
            path.addCurve(to: point(0, 0.2), control1: point(0.34, 1.2), control2: point(0.06, 1.15))
            path.addCurve(to: point(0.5, 0.25), control1: point(0.16, 0.75), control2: point(0.32, -0.25))
            path.closeSubpath()
        }
    }
}

private struct BowTie: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for side in [rect.minX, rect.maxX] {
            path.move(to: CGPoint(x: rect.midX, y: rect.midY))
            path.addLine(to: CGPoint(x: side, y: rect.minY))
            path.addLine(to: CGPoint(x: side, y: rect.maxY))
            path.closeSubpath()
        }
        path.addEllipse(in: CGRect(x: rect.midX - 8, y: rect.midY - 8, width: 16, height: 16))
        return path
    }
}
