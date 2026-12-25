import SwiftUI
import HarnessCore

extension Activity {
    var badgeColor: NSColor {
        switch self {
        case .approval: return .systemOrange
        case .question: return .systemYellow
        case .result: return .systemRed
        case .processing: return .systemBlue
        }
    }

    func foreground(_ scheme: ColorScheme) -> Color {
        if scheme == .light {
            switch self {
            case .question: return Color(red: 0.55, green: 0.40, blue: 0)
            case .approval: return Color(red: 0.77, green: 0.31, blue: 0)
            case .processing: return Color(red: 0.08, green: 0.32, blue: 0.77)
            case .result: return Color(red: 0.81, green: 0.12, blue: 0.16)
            }
        }
        return Color(nsColor: badgeColor)
    }
}

extension Report {
    var details: String {
        Activity.allCases.reversed().compactMap { kind -> String? in
            let n = number(kind)
            return n == 0 ? nil : "\(n) \(kind == .result ? "待查看" : kind.label)"
        }.joined(separator: " · ")
    }
}

struct ActivityIndicator: View {
    let kind: Activity
    var count: Int = 1
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 3) {
            if count > 1 {
                Text("\(count)").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(kind.foreground(scheme)).monospacedDigit()
            }
            let color = Color(nsColor: kind.badgeColor)
            ZStack {
                if kind == .processing && !reducedMotion {
                    Circle().stroke(color.opacity(0.25), lineWidth: 2)
                    Motion(kind: kind)
                } else {
                    if kind == .approval && !reducedMotion { Motion(kind: kind) }
                    Circle().fill(color)
                        .overlay(Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.6))
                }
            }
            .frame(width: 9, height: 9)
            .padding(2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) 个会话\(kind.label)")
    }
}

extension CAAnimation {
    /// Plays on until it is taken away, at a rate that suits a mark a few points
    /// wide. Left alone it would follow the display, up to 120 pictures a second,
    /// which costs the window server about a fifth of a processor.
    func goOn() {
        repeatCount = .infinity
        isRemovedOnCompletion = false
        preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
    }
}

/// The moving part of a mark: the arc that turns while a session works, or the
/// halo that swells while one waits for leave. A mark can be up for hours, and with
/// a SwiftUI animation the app would draw every frame of it itself. An animation on
/// a layer is played by the window server while the app sleeps.
private struct Motion: NSViewRepresentable {
    let kind: Activity
    func makeNSView(context: Context) -> MotionView { MotionView(kind) }
    func updateNSView(_ view: MotionView, context: Context) {}
}

final class MotionView: NSView {
    static let key = "motion"
    let shape = CAShapeLayer()
    private let kind: Activity

    init(_ kind: Activity) {
        self.kind = kind
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        if kind == .processing {
            shape.fillColor = nil
            shape.lineWidth = 2
            shape.lineCap = .round
            shape.strokeEnd = 0.65
        }
        layer?.addSublayer(shape)
    }
    required init?(coder: NSCoder) { nil }

    /// A click belongs to whatever the mark sits on.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        still {
            shape.frame = bounds
            shape.path = CGPath(ellipseIn: bounds, transform: nil)
        }
    }

    override var wantsUpdateLayer: Bool { true }
    /// Runs again when the appearance changes, with the new one in place.
    override func updateLayer() {
        still {
            let color = kind.badgeColor
            if kind == .processing { shape.strokeColor = color.cgColor } else { shape.fillColor = color.withAlphaComponent(0.45).cgColor }
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        still { shape.contentsScale = window?.backingScaleFactor ?? 2 }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { play() }
    }

    private func play() {
        guard shape.animation(forKey: Self.key) == nil else { return }
        func move(_ path: String, _ from: Any, _ to: Any, _ duration: Double) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: path)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            return animation
        }
        let motion: CAAnimation
        if kind == .processing {
            // Clockwise: in a layer the angle grows the other way.
            motion = move("transform.rotation.z", 0, -2 * Double.pi, 1.2)
        } else {
            let swell = CAAnimationGroup()
            // Wider and higher only: "transform.scale" would also give the flat layer depth.
            let grown = NSValue(caTransform3D: CATransform3DMakeScale(1.85, 1.85, 1))
            swell.animations = [move("transform", NSValue(caTransform3D: CATransform3DIdentity), grown, 0.85), move("opacity", 1, 0.1, 0.85)]
            swell.duration = 0.85
            swell.autoreverses = true
            swell.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            motion = swell
        }
        motion.goOn()
        shape.add(motion, forKey: Self.key)
    }

    /// Changes the layer at once, without the fade a layer gives any change by itself.
    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
