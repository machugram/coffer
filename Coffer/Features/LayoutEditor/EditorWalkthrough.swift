import SwiftUI

enum EditorWalkthroughTarget: Hashable {
    case header
    case canvas
    case apps
    case apply
}

struct EditorWalkthroughAnchorKey: PreferenceKey {
    static var defaultValue: [EditorWalkthroughTarget: Anchor<CGRect>] = [:]

    static func reduce(
        value: inout [EditorWalkthroughTarget: Anchor<CGRect>],
        nextValue: () -> [EditorWalkthroughTarget: Anchor<CGRect>]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

extension View {
    func editorWalkthroughAnchor(_ target: EditorWalkthroughTarget) -> some View {
        anchorPreference(key: EditorWalkthroughAnchorKey.self, value: .bounds) { [target: $0] }
    }
}

private enum EditorWalkthroughStep: Int, CaseIterable {
    case canvas
    case apps
    case header
    case apply

    var target: EditorWalkthroughTarget {
        switch self {
        case .canvas: return .canvas
        case .apps: return .apps
        case .header: return .header
        case .apply: return .apply
        }
    }

    var title: String {
        switch self {
        case .canvas: return "The canvas"
        case .apps: return "Apps"
        case .header: return "Screens"
        case .apply: return "Apply"
        }
    }

    var detail: String {
        switch self {
        case .canvas:
            return "This is the screen. Drag a divider and the zones resize with it."
        case .apps:
            return "Drag a running app onto a zone. Split the selected zone from the dock."
        case .header:
            return "Pick which display a workspace targets. Capture takes the windows that are open."
        case .apply:
            return "Apply places clean workspaces immediately. Review opens when apps are missing or ambiguous."
        }
    }
}

struct EditorWalkthroughOverlay: View {
    let regions: [EditorWalkthroughTarget: CGRect]
    let onSkip: () -> Void
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: EditorWalkthroughStep = .canvas

    var body: some View {
        GeometryReader { proxy in
            let hole = holeRect(in: proxy.size)
            ZStack(alignment: .topLeading) {
                SpotlightMask(hole: hole)
                    .fill(Color.black.opacity(0.46), style: FillStyle(eoFill: true))

                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 1.5)
                    .frame(width: hole.width, height: hole.height)
                    .position(x: hole.midX, y: hole.midY)

                if !reduceMotion {
                    TimelineView(.animation) { context in
                        let pulse = 0.35 + 0.65 * (0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 3))
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
                            .frame(width: hole.width + 10, height: hole.height + 10)
                            .scaleEffect(1 + 0.015 * pulse)
                            .opacity(pulse)
                            .position(x: hole.midX, y: hole.midY)
                    }
                    .allowsHitTesting(false)
                }

                card
                    .frame(width: 268)
                    .position(cardCenter(in: proxy.size, hole: hole))
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: hole)
        }
        .contentShape(Rectangle())
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(step.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 4) {
                    ForEach(EditorWalkthroughStep.allCases, id: \.rawValue) { item in
                        Circle()
                            .fill(item == step ? Color.primary : Color.primary.opacity(0.18))
                            .frame(width: 5, height: 5)
                    }
                }
            }

            Text(step.detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            demo
                .frame(height: 86)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )

            HStack {
                Button("Skip") { onSkip() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if step != .canvas {
                    Button("Back") { shift(-1) }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if step.rawValue < EditorWalkthroughStep.apply.rawValue {
                    Button("Next") { shift(1) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                } else {
                    Button("Done") { onFinish() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
        )
    }

    @ViewBuilder
    private var demo: some View {
        switch step {
        case .canvas: DividerSlideDemo()
        case .apps: AppDropDemo()
        case .header: ScreenSetupDemo()
        case .apply: ApplyDemo()
        }
    }

    private func shift(_ delta: Int) {
        guard let next = EditorWalkthroughStep(rawValue: step.rawValue + delta) else { return }
        step = next
    }

    private func holeRect(in size: CGSize) -> CGRect {
        let fallback = CGRect(x: 24, y: 48, width: max(80, size.width - 48), height: max(80, size.height * 0.45))
        let raw = regions[step.target] ?? fallback
        let expanded = raw.insetBy(dx: -4, dy: -3)
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
        let clipped = expanded.intersection(bounds)
        return clipped.isNull || clipped.width < 8 || clipped.height < 8 ? fallback : clipped
    }

    private func cardCenter(in size: CGSize, hole: CGRect) -> CGPoint {
        let card = CGSize(width: 268, height: 214)
        let margin: CGFloat = 14
        let y: CGFloat
        if hole.height > 200 {
            y = min(hole.maxY - card.height / 2 - 12, size.height - card.height / 2 - margin)
        } else if hole.maxY + 10 + card.height <= size.height - margin {
            y = hole.maxY + 10 + card.height / 2
        } else {
            y = hole.minY - 10 - card.height / 2
        }
        let x = min(max(margin + card.width / 2, hole.midX), size.width - margin - card.width / 2)
        return CGPoint(
            x: x,
            y: min(max(margin + card.height / 2, y), size.height - margin - card.height / 2)
        )
    }
}

private struct SpotlightMask: Shape {
    var hole: CGRect

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get {
            AnimatablePair(
                AnimatablePair(hole.origin.x, hole.origin.y),
                AnimatablePair(hole.size.width, hole.size.height)
            )
        }
        set {
            hole = CGRect(
                x: newValue.first.first,
                y: newValue.first.second,
                width: newValue.second.first,
                height: newValue.second.second
            )
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(
            in: hole,
            cornerSize: CGSize(width: 10, height: 10),
            style: .continuous
        )
        return path
    }
}

private struct DividerSlideDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            render(split: 0.56)
        } else {
            TimelineView(.animation) { context in
                let phase = wave(context.date, period: 2.2)
                render(split: 0.36 + phase * 0.28)
            }
        }
    }

    private func render(split: Double) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width - 20
            let height = proxy.size.height - 20
            let leftWidth = max(16, (width - 8) * split)
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.accentColor.opacity(0.22))
                        .frame(width: leftWidth)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                }
                .padding(4)
                Capsule()
                    .fill(Color.accentColor.opacity(0.85))
                    .frame(width: 3, height: 18)
                    .position(x: 10 + leftWidth, y: proxy.size.height / 2)
            }
            .frame(width: width, height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
    }
}

private struct AppDropDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            render(phase: 0.65, travel: 1.0, seated: true)
        } else {
            TimelineView(.animation) { context in
                let phase = saw(context.date, period: 2.6)
                let travel = ease(min(1, max(0, (phase - 0.12) / 0.42)))
                let seated = phase > 0.54 && phase < 0.86
                render(phase: phase, travel: travel, seated: seated)
            }
        }
    }

    private func render(phase: Double, travel: Double, seated: Bool) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                HStack(spacing: 4) {
                    zone(highlighted: seated)
                    zone(highlighted: false)
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .frame(height: 48)

                pill
                    .opacity(phase < 0.9 ? 1 : Double((1 - phase) / 0.1))
                    .position(
                        x: proxy.size.width * (0.72 - travel * 0.42),
                        y: 68 - travel * 40
                    )
            }
        }
    }

    private func zone(highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(highlighted ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.06))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(highlighted ? Color.accentColor : Color.clear, lineWidth: 1)
            )
            .frame(maxWidth: .infinity)
            .frame(height: 40)
    }

    private var pill: some View {
        HStack(spacing: 4) {
            Circle().fill(Color.accentColor).frame(width: 6, height: 6)
            Text("Safari")
                .font(.system(size: 10, weight: .semibold))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }
}

private struct ScreenSetupDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            render(secondScreen: true, flash: false)
        } else {
            TimelineView(.animation) { context in
                let phase = saw(context.date, period: 2.8)
                let secondScreen = phase > 0.38 && phase < 0.82
                let flash = phase > 0.58 && phase < 0.74
                render(secondScreen: secondScreen, flash: flash)
            }
        }
    }

    private func render(secondScreen: Bool, flash: Bool) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.06))
                Capsule()
                    .fill(Color.accentColor.opacity(0.22))
                    .frame(width: 55)
                    .padding(2)
                    .offset(x: secondScreen ? 55 : 0)
                HStack(spacing: 0) {
                    Text("Screen 1")
                        .frame(maxWidth: .infinity)
                    Text("Screen 2")
                        .frame(maxWidth: .infinity)
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.primary)
            }
            .frame(width: 114, height: 22)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: secondScreen)

            Image(systemName: "camera.viewfinder")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(flash ? Color.accentColor : Color.secondary)
                .scaleEffect(flash ? 1.12 : 1)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: flash)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ApplyDemo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            render(phase: 0.6, pressed: false)
        } else {
            TimelineView(.animation) { context in
                let phase = saw(context.date, period: 2.6)
                let pressed = phase > 0.68 && phase < 0.84
                render(phase: phase, pressed: pressed)
            }
        }
    }

    private func render(phase: Double, pressed: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                checkRow("Display", visible: phase > 0.16)
                checkRow("Windows", visible: phase > 0.34)
                checkRow("Zones", visible: phase > 0.5)
            }
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: pressed ? "checkmark" : "play.fill")
                    .font(.system(size: 10, weight: .bold))
                Text("Apply")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.accentColor))
            .scaleEffect(pressed ? 0.92 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: pressed)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func checkRow(_ title: String, visible: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: visible ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 10))
                .foregroundStyle(visible ? Color.accentColor : Color.secondary)
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .opacity(visible ? 1 : 0.45)
    }
}

private func saw(_ date: Date, period: Double) -> Double {
    date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
}

private func wave(_ date: Date, period: Double) -> Double {
    0.5 + 0.5 * sin(date.timeIntervalSinceReferenceDate / period * .pi * 2)
}

private func ease(_ t: Double) -> Double {
    t * t * (3 - 2 * t)
}
