import AppKit
import SwiftUI

enum TutorialStep: Int, CaseIterable, Identifiable {
    case splash
    case input
    case processing
    case review
    case finish

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .splash: "Meet Parrocchettami"
        case .input: "Drop audio or record"
        case .processing: "Start the queue"
        case .review: "Catch uncertain words"
        case .finish: "Finish in your format"
        }
    }

    var message: String {
        switch self {
        case .splash:
            "Fast, private transcription that stays on your Mac."
        case .input:
            "Drop a file to transcribe it, choose several to build a queue, or pick a microphone and press Record."
        case .processing:
            "Set a language for each file, then choose Start Queue. You can read other transcripts while it runs."
        case .review:
            "Choose Review to jump between highlighted words. Use the pencil to correct them."
        case .finish:
            "Pick a format, then choose Export to save a file. You can reopen transcripts from the sidebar."
        }
    }

    var mascot: TutorialMascotPose {
        switch self {
        case .splash, .finish: .waving
        case .input: .flying
        case .processing: .base
        case .review: .thinking
        }
    }

    var target: TutorialTarget? {
        switch self {
        case .splash: nil
        case .input: .input
        case .processing: .queue
        case .review: .confidence
        case .finish: .export
        }
    }

    var guidedIndex: Int { rawValue }
}

enum TutorialTarget: Hashable {
    case input
    case queue
    case confidence
    case export
}

struct TutorialTargetPreferenceKey: PreferenceKey {
    static var defaultValue: [TutorialTarget: Anchor<CGRect>] = [:]

    static func reduce(
        value: inout [TutorialTarget: Anchor<CGRect>],
        nextValue: () -> [TutorialTarget: Anchor<CGRect>]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func tutorialTarget(_ target: TutorialTarget) -> some View {
        anchorPreference(key: TutorialTargetPreferenceKey.self, value: .bounds) {
            [target: $0]
        }
    }
}

enum TutorialMascotPose: String {
    case base = "parrocchetto-base"
    case flying = "parrocchetto-flying"
    case thinking = "parrocchetto-thinking"
    case waving = "parrocchetto-waving"

    var image: NSImage? {
        TutorialAssetLoader.image(named: rawValue)
    }
}

private enum TutorialAssetLoader {
    static func image(named name: String) -> NSImage? {
        candidateDirectories
            .map { $0.appendingPathComponent("\(name).png") }
            .compactMap(NSImage.init(contentsOf:))
            .first
    }

    private static var candidateDirectories: [URL] {
        var directories: [URL] = []

        if let resources = Bundle.main.resourceURL {
            directories.append(resources.appendingPathComponent("Tutorial", isDirectory: true))
        }

        if let projectRoot = ProcessInfo.processInfo.environment["PARROCCHETTAMI_HOME"] {
            directories.append(
                URL(fileURLWithPath: projectRoot, isDirectory: true)
                    .appendingPathComponent("Assets/Tutorial", isDirectory: true)
            )
        }

        let workingDirectory = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        directories.append(workingDirectory.appendingPathComponent("Assets/Tutorial", isDirectory: true))
        directories.append(workingDirectory.deletingLastPathComponent().appendingPathComponent("Assets/Tutorial", isDirectory: true))
        return directories
    }
}

private enum TutorialSound {
    case arrive
    case move
    case complete

    @MainActor
    func play() {
        let name: NSSound.Name = switch self {
        case .arrive: NSSound.Name("Tink")
        case .move: NSSound.Name("Pop")
        case .complete: NSSound.Name("Glass")
        }

        guard let sound = NSSound(named: name) else { return }
        sound.stop()
        sound.volume = 0.28
        sound.play()
    }
}

struct TutorialView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @Binding var step: TutorialStep
    let targetFrame: CGRect?
    let canvasSize: CGSize
    let onFinish: () -> Void
    let onSkip: () -> Void

    @State private var pulse = false
    @State private var splashVisible = false
    @AccessibilityFocusState private var coachmarkHasFocus: Bool

    var body: some View {
        ZStack {
            if step == .splash {
                splash
                    .transition(.opacity)
            } else {
                guidedOverlay
                    .transition(.opacity)
            }
        }
        .onAppear {
            TutorialSound.arrive.play()
            revealSplash()
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .onChange(of: step) { _, newStep in
            if newStep == .splash {
                splashVisible = false
                revealSplash()
            }
            if newStep != .splash {
                DispatchQueue.main.async { coachmarkHasFocus = true }
            }
        }
        .onExitCommand(perform: skip)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Parrocchettami quick tour")
    }

    private var splash: some View {
        ZStack {
            Group {
                if reduceTransparency {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    Rectangle().fill(.regularMaterial)
                }
            }
            .ignoresSafeArea()

            RadialGradient(
                colors: [Color.accentColor.opacity(0.18), Color.green.opacity(0.09), .clear],
                center: UnitPoint(x: 0.5, y: 0.38),
                startRadius: 24,
                endRadius: min(canvasSize.width, canvasSize.height) * 0.58
            )
            .ignoresSafeArea()
            .accessibilityHidden(true)

            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.09))
                        .frame(width: 210, height: 210)

                    Circle()
                        .stroke(
                            AngularGradient(
                                colors: [Color.accentColor.opacity(0.62), Color.purple.opacity(0.32), Color.green.opacity(0.42), Color.accentColor.opacity(0.62)],
                                center: .center
                            ),
                            lineWidth: 2
                        )
                        .frame(width: 210, height: 210)
                        .scaleEffect(reduceMotion ? 1 : (pulse ? 1.035 : 0.98))
                        .opacity(reduceMotion ? 0.55 : (pulse ? 0.72 : 0.38))

                    if let image = TutorialMascotPose.waving.image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 238, height: 222)
                            .accessibilityLabel("Waving Parrocchettami parakeet")
                    }
                }
                .accessibilityElement(children: .combine)

                VStack(spacing: 8) {
                    Text(step.title)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .tracking(-0.7)
                    Text(step.message)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 0) {
                    valuePoint("Private", icon: "lock.fill", detail: "Offline by design")
                    Divider().frame(height: 34)
                    valuePoint("Flexible", icon: "square.stack.3d.up", detail: "One file or a batch")
                    Divider().frame(height: 34)
                    valuePoint("Reviewable", icon: "text.badge.checkmark", detail: "Confidence built in")
                }
                .frame(maxWidth: 560)
                .padding(.vertical, 12)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack(spacing: 14) {
                    Button("Not now", action: skip)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)

                    Button("Show me around", action: goForward)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: 620)
            .padding(40)
            .opacity(splashVisible ? 1 : 0)
            .offset(y: reduceMotion ? 0 : (splashVisible ? 0 : 10))
        }
    }

    private func valuePoint(_ title: String, icon: String, detail: String) -> some View {
        VStack(spacing: 4) {
            Label(title, systemImage: icon)
                .font(.callout.weight(.semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var guidedOverlay: some View {
        let spotlight = expandedTargetFrame

        ZStack {
            SpotlightMask(spotlightRect: spotlight)
                .fill(Color.black.opacity(reduceTransparency ? 0.64 : 0.48), style: FillStyle(eoFill: true))
                .ignoresSafeArea()

            if let spotlight {
                targetGlow(around: spotlight)

                coachmark
                    .position(coachmarkPosition(for: spotlight))
                    .id(step)
                    .transition(coachmarkTransition)
            } else {
                coachmark
                    .position(x: canvasSize.width / 2, y: canvasSize.height / 2)
                    .id(step)
                    .transition(coachmarkTransition)
            }
        }
    }

    private var expandedTargetFrame: CGRect? {
        guard let targetFrame else { return nil }

        switch step.target {
        case .confidence:
            return targetFrame.insetBy(dx: -3, dy: -2)
        case .export:
            return targetFrame.insetBy(dx: -3, dy: -2)
        case .input, .queue:
            return targetFrame.insetBy(dx: -8, dy: -8)
        case .none:
            return targetFrame
        }
    }

    private func targetGlow(around frame: CGRect) -> some View {
        RoundedRectangle(cornerRadius: targetCornerRadius, style: .continuous)
            .stroke(Color.accentColor, lineWidth: 3)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .opacity(reduceMotion ? 0.9 : (pulse ? 1 : 0.68))
            .shadow(color: Color.accentColor.opacity(0.34), radius: pulse ? 11 : 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var targetCornerRadius: CGFloat {
        switch step.target {
        case .input: 20
        case .queue: 16
        case .confidence: 9
        case .export: 10
        case .none: 16
        }
    }

    private var coachmark: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                if let image = step.mascot.image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 62, height: 66)
                        .accessibilityLabel("Parrocchettami parakeet guide")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("STEP \(step.guidedIndex) OF 4")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .tracking(0.5)
                    Text(step.title)
                        .font(.headline)
                        .accessibilityFocused($coachmarkHasFocus)
                }

                Spacer(minLength: 0)
            }

            Text(step.message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 9) {
                if step != .input {
                    Button("Back", action: goBack)
                }

                Spacer()

                Button("Skip", action: skip)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                Button(step == .finish ? "Done" : "Next", action: goForward)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(17)
        .frame(width: coachmarkWidth)
        .background(
            reduceTransparency ? Color(nsColor: .windowBackgroundColor) : Color.clear,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.24), radius: 24, y: 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tutorial step \(step.guidedIndex) of 4: \(step.title)")
    }

    private var coachmarkTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98))
    }

    private func coachmarkPosition(for frame: CGRect) -> CGPoint {
        let width = coachmarkWidth
        let height: CGFloat = 218
        let margin: CGFloat = 20
        let gap: CGFloat = 18

        let fitsRight = frame.maxX + gap + width + margin <= canvasSize.width
        let fitsLeft = frame.minX - gap - width - margin >= 0
        let fitsBelow = frame.maxY + gap + height + margin <= canvasSize.height

        let proposed: CGPoint
        if step == .input, fitsRight {
            proposed = CGPoint(x: frame.maxX + gap + width / 2, y: frame.midY)
        } else if (step == .review || step == .finish), fitsLeft {
            proposed = CGPoint(x: frame.minX - gap - width / 2, y: frame.midY)
        } else if fitsBelow || step == .input || step == .processing {
            proposed = CGPoint(x: frame.midX, y: frame.maxY + gap + height / 2)
        } else {
            proposed = CGPoint(x: frame.midX, y: frame.minY - gap - height / 2)
        }

        return CGPoint(
            x: min(max(proposed.x, width / 2 + margin), canvasSize.width - width / 2 - margin),
            y: min(max(proposed.y, height / 2 + margin), canvasSize.height - height / 2 - margin)
        )
    }

    private var coachmarkWidth: CGFloat {
        min(370, max(292, canvasSize.width - 40))
    }

    private func revealSplash() {
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .easeOut(duration: 0.34)) {
            splashVisible = true
        }
    }

    private func goForward() {
        guard let next = TutorialStep(rawValue: step.rawValue + 1) else {
            TutorialSound.complete.play()
            onFinish()
            return
        }

        TutorialSound.move.play()
        withAnimation(stepAnimation) {
            step = next
        }
    }

    private func goBack() {
        guard let previous = TutorialStep(rawValue: step.rawValue - 1) else { return }
        TutorialSound.move.play()
        withAnimation(stepAnimation) {
            step = previous
        }
    }

    private func skip() {
        TutorialSound.move.play()
        onSkip()
    }

    private var stepAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 1)
    }
}

private struct SpotlightMask: Shape {
    let spotlightRect: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        if let spotlightRect {
            path.addRoundedRect(
                in: spotlightRect,
                cornerSize: CGSize(width: 18, height: 18)
            )
        }
        return path
    }
}
