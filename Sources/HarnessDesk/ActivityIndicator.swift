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
                    Circle().trim(from: 0, to: 0.65)
                        .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .phaseAnimator([false, true]) { view, moving in
                            view.rotationEffect(.degrees(moving ? 360 : 0))
                        } animation: { moving in moving ? .linear(duration: 1.2) : nil }
                } else {
                    if kind == .approval && !reducedMotion {
                        Circle().fill(color.opacity(0.45))
                            .phaseAnimator([false, true]) { view, expanded in
                                view.scaleEffect(expanded ? 1.85 : 1).opacity(expanded ? 0.1 : 1)
                            } animation: { _ in .easeInOut(duration: 0.85) }
                    }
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
