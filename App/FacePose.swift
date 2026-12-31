import SwiftUI

/// Una mano de guante, colocada respecto al centro de la esfera.
struct HandPose: Equatable {
    var x: CGFloat
    var y: CGFloat
    var rotation: Double = 0
    /// Lo estirado que está cada dedo, del pulgar al meñique.
    var fingers: [CGFloat] = [0.3, 0.3, 0.3, 0.3, 0.3]
    var scale: CGFloat = 1
    var isVisible = true

    static let open: [CGFloat] = [1, 1, 1, 1, 1]
    static let loose: [CGFloat] = [0.8, 0.75, 0.8, 0.75, 0.65]
    static let pointing: [CGFloat] = [0.35, 1, 0.12, 0.1, 0.1]
    static let thumbUp: [CGFloat] = [1.15, 0.1, 0.1, 0.1, 0.1]
    static let precise: [CGFloat] = [0.55, 0.45, 1, 1, 0.95]

    /// Escondida detrás de la esfera.
    static func hidden(x: CGFloat) -> HandPose { HandPose(x: x, y: 60, scale: 0.2, isVisible: false) }
}

struct EyePose: Equatable {
    var height: CGFloat = 29
    var browOffset: CGFloat = 0
    var browAngle: Double = 0
    /// Cerrado hacia arriba, como al reír.
    var isSmiling = false
}

/// Un gesto de Alfred: cómo están la esfera, los ojos y las manos.
struct FacePose: Equatable {
    var tilt: Double = 0
    var lift: CGFloat = 0
    var stretch = CGSize(width: 1, height: 1)
    var gaze = CGSize.zero
    var left = EyePose()
    var right = EyePose()
    var leftHand = HandPose.hidden(x: -60)
    var rightHand = HandPose.hidden(x: 60)

    /// A la espera, pero despierto: mira alrededor, sonríe y de vez en cuando saluda.
    static let resting = [
        FacePose(left: EyePose(height: 27, browOffset: -2), right: EyePose(height: 27, browOffset: -2)),
        // Mira a un lado y al otro.
        FacePose(tilt: -4, gaze: CGSize(width: -7, height: -1),
                 left: EyePose(height: 27, browOffset: -3, browAngle: -3), right: EyePose(height: 27, browOffset: -3, browAngle: 3)),
        FacePose(tilt: 4, gaze: CGSize(width: 7, height: -1),
                 left: EyePose(height: 27, browOffset: -3, browAngle: -3), right: EyePose(height: 27, browOffset: -3, browAngle: 3)),
        // Curioso, mira hacia arriba.
        FacePose(tilt: 6, lift: -2, gaze: CGSize(width: 3, height: -7),
                 left: EyePose(height: 29, browOffset: -7, browAngle: -5), right: EyePose(height: 27, browOffset: -2, browAngle: 4)),
        // Contento.
        FacePose(lift: -3, left: EyePose(browOffset: -4, browAngle: -6, isSmiling: true),
                 right: EyePose(browOffset: -4, browAngle: 6, isSmiling: true)),
        // Guiña un ojo.
        FacePose(tilt: 5, left: EyePose(height: 29, browOffset: -5, browAngle: -4),
                 right: EyePose(browOffset: 1, browAngle: 5, isSmiling: true)),
        // Saluda.
        FacePose(tilt: 5, left: EyePose(browOffset: -5, browAngle: -6, isSmiling: true),
                 right: EyePose(browOffset: -5, browAngle: 6, isSmiling: true),
                 rightHand: HandPose(x: 82, y: -20, rotation: 16, fingers: HandPose.open)),
    ]

    /// Con la mano en la oreja.
    static let listening = [
        FacePose(tilt: -7, gaze: CGSize(width: 3, height: 0),
                 left: EyePose(height: 36, browOffset: -6, browAngle: -6),
                 right: EyePose(height: 36, browOffset: -3, browAngle: 4),
                 rightHand: HandPose(x: 74, y: -4, rotation: -24, fingers: HandPose.loose)),
        FacePose(tilt: 5, lift: 2, gaze: CGSize(width: 0, height: 2),
                 left: EyePose(height: 33, browOffset: -3, browAngle: -4),
                 right: EyePose(height: 33, browOffset: -6, browAngle: 6),
                 rightHand: HandPose(x: 74, y: -6, rotation: -20, fingers: HandPose.loose)),
    ]

    /// Con el dedo en la barbilla.
    static let thinking = [
        FacePose(tilt: 6, gaze: CGSize(width: 7, height: -8),
                 left: EyePose(height: 25, browOffset: 1, browAngle: 6),
                 right: EyePose(browOffset: -7, browAngle: 8),
                 rightHand: HandPose(x: 34, y: 62, rotation: -28, fingers: HandPose.pointing, scale: 0.9)),
        FacePose(tilt: -6, gaze: CGSize(width: -7, height: -8),
                 left: EyePose(browOffset: -7, browAngle: -8),
                 right: EyePose(height: 25, browOffset: 1, browAngle: -6),
                 rightHand: HandPose(x: 30, y: 64, rotation: -34, fingers: HandPose.pointing, scale: 0.9)),
    ]

    static let speaking = [
        // Abre las manos.
        FacePose(stretch: CGSize(width: 0.98, height: 1.03),
                 left: EyePose(height: 30, browOffset: -5, browAngle: -6),
                 right: EyePose(height: 30, browOffset: -5, browAngle: 6),
                 leftHand: HandPose(x: -84, y: 24, rotation: -32, fingers: HandPose.open),
                 rightHand: HandPose(x: 84, y: 24, rotation: 32, fingers: HandPose.open)),
        // Señala hacia arriba.
        FacePose(tilt: 5, gaze: CGSize(width: 4, height: -3),
                 left: EyePose(height: 33, browOffset: -7, browAngle: -8),
                 right: EyePose(height: 27, browAngle: -6),
                 rightHand: HandPose(x: 80, y: -30, rotation: 10, fingers: HandPose.pointing, scale: 1.05)),
        // Se ríe con las manos en alto.
        FacePose(tilt: -6, lift: -6,
                 left: EyePose(browOffset: -5, browAngle: -8, isSmiling: true),
                 right: EyePose(browOffset: -5, browAngle: 8, isSmiling: true),
                 leftHand: HandPose(x: -78, y: -24, rotation: -18, fingers: HandPose.open, scale: 0.95),
                 rightHand: HandPose(x: 78, y: -24, rotation: 18, fingers: HandPose.open, scale: 0.95)),
        // Se encoge de hombros.
        FacePose(tilt: 9, lift: 3, gaze: CGSize(width: -5, height: 0),
                 left: EyePose(height: 24, browOffset: 3, browAngle: 10),
                 right: EyePose(height: 34, browOffset: -9, browAngle: 10),
                 leftHand: HandPose(x: -86, y: 10, rotation: -62, fingers: HandPose.open),
                 rightHand: HandPose(x: 86, y: 10, rotation: 62, fingers: HandPose.open)),
        // Guiña un ojo y levanta el pulgar.
        FacePose(tilt: 5,
                 left: EyePose(height: 31, browOffset: -6, browAngle: -5),
                 right: EyePose(browOffset: 1, browAngle: 5, isSmiling: true),
                 rightHand: HandPose(x: 80, y: 14, fingers: HandPose.thumbUp, scale: 1.05)),
        // Precisa un detalle.
        FacePose(tilt: -5, gaze: CGSize(width: 0, height: 3),
                 left: EyePose(height: 21, browOffset: 5, browAngle: 9),
                 right: EyePose(height: 21, browOffset: 5, browAngle: -9),
                 leftHand: HandPose(x: -76, y: 30, rotation: 14, fingers: HandPose.precise)),
        // Se sorprende.
        FacePose(lift: -5, stretch: CGSize(width: 0.95, height: 1.06),
                 left: EyePose(height: 39, browOffset: -9, browAngle: -7),
                 right: EyePose(height: 39, browOffset: -9, browAngle: 7),
                 leftHand: HandPose(x: -76, y: 34, rotation: 20, fingers: HandPose.open, scale: 0.9),
                 rightHand: HandPose(x: 76, y: 34, rotation: -20, fingers: HandPose.open, scale: 0.9)),
        // Saluda.
        FacePose(tilt: 7,
                 left: EyePose(browOffset: -6, browAngle: -6, isSmiling: true),
                 right: EyePose(browOffset: -6, browAngle: 6, isSmiling: true),
                 rightHand: HandPose(x: 82, y: -26, rotation: 18, fingers: HandPose.open, scale: 1.05)),
        // Mira a un lado, sin manos.
        FacePose(tilt: -8, gaze: CGSize(width: -8, height: -2),
                 left: EyePose(browOffset: -4, browAngle: -4),
                 right: EyePose(height: 32, browOffset: -6, browAngle: 6)),
    ]
}
