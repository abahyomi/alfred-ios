import AlfredCore
import SwiftUI

/// La cara de Alfred: una esfera de luz que gesticula. Se dibuja sobre 260 × 220 puntos y se adapta al hueco.
struct FaceView: View {
    enum Mode: CaseIterable { case resting, listening, thinking, speaking }

    let mode: Mode
    let mouth: MouthShape

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var pose = FacePose.resting[0]
    @State private var isBlinking = false

    var body: some View {
        GeometryReader { space in
            let scale = min(space.size.width / 260, space.size.height / 220)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: isStill)) { timeline in
                drawing(at: isStill ? 0 : timeline.date.timeIntervalSinceReferenceDate)
            }
            .frame(width: 260, height: 220)
            .scaleEffect(scale)
            .frame(width: space.size.width, height: space.size.height)
        }
        .contentShape(Rectangle())
        .task(id: "\(mode) \(isHidden)") { if !isHidden { await gesture() } }
        .task(id: isHidden) { if !isHidden { await blink() } }
        .accessibilityElement()
        .accessibilityIdentifier("cara")
        .accessibilityLabel("Cara de Alfred")
        .accessibilityValue(description)
        .accessibilityAddTraits(.isButton)
    }

    /// En segundo plano nadie la ve, y moverla no deja a Alfred atender a tiempo lo que iOS le pide desde un aviso.
    private var isHidden: Bool { phase == .background }

    private var isStill: Bool {
        if isHidden { return true }
        #if DEBUG
        // Las pruebas esperan a que la pantalla se quede quieta antes de tocarla.
        if ProcessInfo.processInfo.environment["SIN_MOVIMIENTO"] != nil { return true }
        #endif
        return reduceMotion
    }

    // MARK: - Movimiento

    /// Va cambiando de gesto mientras dura cada estado.
    private func gesture() async {
        let (poses, pause): ([FacePose], ClosedRange<Double>) = switch mode {
        case .resting: (FacePose.resting, 2.2...4.2)
        case .listening: (FacePose.listening, 2.2...3.2)
        case .thinking: (FacePose.thinking, 1.6...2.2)
        case .speaking: (FacePose.speaking, 1.1...1.8)
        }
        while !Task.isCancelled {
            withAnimation(.spring(duration: 0.55, bounce: 0.35)) {
                pose = poses.filter { $0 != pose }.randomElement() ?? poses[0]
            }
            try? await Task.sleep(for: .seconds(.random(in: pause)))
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

    // MARK: - Dibujo

    private func drawing(at time: Double) -> some View {
        let sway = sin(time * 5) * 4
        return ZStack {
            glow
                .scaleEffect(1 + 0.04 * sin(time * 3) + mouthSize.height * 0.003)
                .opacity(mode == .resting ? 0.75 : 1)
            ZStack {
                sphere(at: time)
                features.offset(pose.gaze)
            }
            .scaleEffect(pose.stretch)
            .rotationEffect(.degrees(pose.tilt))
            .offset(y: pose.lift + 2.2 * sin(time * 2.1))
            HandView(pose: pose.leftHand, outline: palette.dark, isMirrored: false, sway: sway)
            HandView(pose: pose.rightHand, outline: palette.dark, isMirrored: true, sway: -sway)
        }
        .animation(.easeInOut(duration: 0.7), value: mode)
    }

    private var palette: Palette { Palette.of(mode) }

    private var glow: some View {
        ZStack {
            ForEach(Mode.allCases, id: \.self) { each in
                let color = Palette.of(each).main
                Circle()
                    .fill(RadialGradient(colors: [color.opacity(0.5), color.opacity(0)], center: .center,
                                         startRadius: 50, endRadius: 90))
                    .opacity(each == mode ? 1 : 0)
            }
        }
        .frame(width: 180, height: 180)
    }

    /// Un color encima de otro: así el cambio es un fundido y no un salto.
    private func sphere(at time: Double) -> some View {
        ZStack {
            ForEach(Mode.allCases, id: \.self) { each in
                let palette = Palette.of(each)
                Circle()
                    .fill(RadialGradient(colors: [palette.light, palette.main, palette.dark],
                                         center: UnitPoint(x: 0.35, y: 0.26), startRadius: 0, endRadius: 108))
                    .opacity(each == mode || each == .resting ? 1 : 0)
            }
            Ellipse()
                .fill(palette.light.opacity(0.5))
                .frame(width: 116, height: 48)
                .blur(radius: 9)
                .offset(x: 26 * sin(time * 0.9), y: 46 + 8 * cos(time * 0.7))
            Ellipse()
                .fill(.white.opacity(0.16))
                .frame(width: 52, height: 36)
                .blur(radius: 7)
                .offset(x: -30 + 18 * cos(time * 1.1), y: 20 + 14 * sin(time * 0.8))
            Ellipse()
                .fill(.white.opacity(0.45))
                .frame(width: 42, height: 15)
                .rotationEffect(.degrees(-24))
                .offset(x: -37, y: -33)
        }
        .frame(width: 124, height: 124)
        .clipShape(Circle())
    }

    private var features: some View {
        ZStack {
            eye(pose.left).offset(x: -22)
            eye(pose.right).offset(x: 22)
            mouthDrawing.offset(y: 27)
        }
    }

    private func eye(_ eye: EyePose) -> some View {
        ZStack {
            Capsule()
                .fill(.white)
                .frame(width: 16.4, height: eye.height)
                .scaleEffect(y: isBlinking ? 0.1 : 1)
                .opacity(eye.isSmiling ? 0 : 1)
            Arc(depth: -1)
                .stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .frame(width: 22, height: 10)
                .opacity(eye.isSmiling ? 1 : 0)
            Capsule()
                .fill(.white.opacity(0.92))
                .frame(width: 20, height: 4.4)
                .rotationEffect(.degrees(eye.browAngle))
                .offset(y: -24 + eye.browOffset)
        }
        .offset(y: -10)
    }

    @ViewBuilder
    private var mouthDrawing: some View {
        if mode == .speaking {
            let size = mouthSize
            Capsule()
                .fill(.white)
                .overlay(alignment: .bottom) {
                    Ellipse()
                        .fill(palette.main.opacity(0.55))
                        .frame(width: size.width * 0.54, height: size.height * 0.36)
                        .padding(.bottom, size.height * 0.1)
                }
                .frame(width: size.width, height: size.height)
                .animation(.easeOut(duration: 0.08), value: mouth)
        } else {
            Arc(depth: 1)
                .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .frame(width: 22, height: 6)
        }
    }

    private var mouthSize: CGSize {
        guard mode == .speaking else { return .zero }
        return switch mouth {
        case .closed: CGSize(width: 26, height: 5)
        case .a: CGSize(width: 34, height: 28)
        case .e: CGSize(width: 37, height: 17)
        case .i: CGSize(width: 38, height: 10)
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
}

private struct Palette {
    let light: Color
    let main: Color
    let dark: Color

    private init(_ light: UInt32, _ main: UInt32, _ dark: UInt32) {
        func color(_ hex: UInt32) -> Color {
            Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        }
        self.light = color(light)
        self.main = color(main)
        self.dark = color(dark)
    }

    /// Los del icono.
    private static let green = Palette(0xC8FFBE, 0x26C462, 0x066850)
    private static let blue = Palette(0x96ECFF, 0x2E86FF, 0x2638D6)
    private static let violet = Palette(0xE8B2FF, 0x9654F6, 0x4228BE)
    private static let red = Palette(0xFFB096, 0xF53448, 0x9E0C3E)

    static func of(_ mode: FaceView.Mode) -> Palette {
        switch mode {
        case .resting: green
        case .listening: blue
        case .thinking: violet
        case .speaking: red
        }
    }
}

/// Una mano de guante blanco, dibujada para el lado izquierdo; la derecha es su reflejo.
private struct HandView: View {
    let pose: HandPose
    let outline: Color
    let isMirrored: Bool
    let sway: Double

    /// Base, inclinación y longitud del índice al meñique.
    private static let fingers: [(x: CGFloat, y: CGFloat, angle: Double, length: CGFloat)] = [
        (11, -9, 9, 22), (3.6, -12, 3, 24.6), (-3.8, -11.5, -4, 23.1), (-10.6, -8, -11, 19.4),
    ]

    var body: some View {
        ZStack {
            shape(growth: 1.7).foregroundStyle(outline)
            shape(growth: -1.7).foregroundStyle(.white)
        }
        .scaleEffect(x: isMirrored ? -pose.scale : pose.scale, y: pose.scale)
        .rotationEffect(.degrees(pose.rotation + sway))
        .offset(x: pose.x, y: pose.y)
        .opacity(pose.isVisible ? 1 : 0)
    }

    /// Lo que se levanta el pulgar.
    private var raised: CGFloat { max(0, pose.fingers[0] - 1) }

    private func shape(growth: CGFloat) -> some View {
        ZStack {
            ForEach(Self.fingers.indices, id: \.self) { index in
                let finger = Self.fingers[index]
                digit(length: max(5, finger.length * pose.fingers[index + 1]) + 4, width: 8.2, growth: growth)
                    .rotationEffect(.degrees(finger.angle))
                    .offset(x: finger.x, y: finger.y)
            }
            // El pulgar sale hacia un lado y, estirado del todo, hacia arriba.
            digit(length: 18 * pose.fingers[0] + raised * 70 + 6, width: 9.2, growth: growth)
                .rotationEffect(.degrees(58 - Double(raised) * 330))
                .offset(x: 13, y: 6)
            RoundedRectangle(cornerRadius: 13 + growth)
                .frame(width: 32 + growth * 2, height: 30 + growth * 2)
                .offset(y: 2)
        }
    }

    /// Un dedo que crece hacia arriba desde el centro.
    private func digit(length: CGFloat, width: CGFloat, growth: CGFloat) -> some View {
        Capsule()
            .frame(width: width + growth * 2, height: length + growth * 2)
            .offset(y: 4 - length / 2)
    }
}

/// Un arco: hacia abajo sonríe y hacia arriba es un ojo que ríe.
private struct Arc: Shape {
    var depth: CGFloat

    var animatableData: CGFloat {
        get { depth }
        set { depth = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            let ends = depth < 0 ? rect.maxY : rect.minY
            path.move(to: CGPoint(x: rect.minX, y: ends))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: ends),
                              control: CGPoint(x: rect.midX, y: ends + depth * rect.height * 2))
        }
    }
}
