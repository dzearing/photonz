import AppKit
import PhotonzCore
import SwiftUI

/// Bottom-right capture toasts (replaces popping the whole history overlay after
/// a capture). Each toast is its own borderless, non-activating panel so the
/// gaps between toasts let clicks fall through to whatever's underneath, and the
/// stack can re-flow by animating each panel's frame independently.
///
/// Newest toast sits in the corner; older ones stack upward. Adding pushes the
/// stack up; dismissing lets the ones above slide back down. Each toast holds
/// full opacity for 3.5 s, fades over the next 1.5 s, then removes itself, so it
/// is gone 5 s after it appears (`ToastCorner`) — unless the pointer is over
/// it, which pins it open and reveals Edit / Dismiss.
@MainActor
final class ToastController {
    private final class Item {
        let id = UUID()
        let panel: NSPanel
        /// Non-nil for a progress toast (GIF prep), so it can be updated/dismissed
        /// via its handle instead of the auto-fade lifecycle.
        let progress: ToastProgress?
        /// What a non-progress toast is saying, so a probe can read the corner.
        /// Asked each time, because a recording's toast changes its words when
        /// the file lands.
        let message: () -> String?
        /// The capture this toast is for, so a copy that turns out to have
        /// failed can take its "Copied" down.
        let capture: URL?
        init(panel: NSPanel, progress: ToastProgress? = nil, capture: URL? = nil,
             message: @escaping () -> String? = { nil }) {
            self.panel = panel
            self.progress = progress
            self.capture = capture
            self.message = message
        }
    }

    /// Index 0 is the newest (corner-most) toast; later indices stack upward.
    private var items: [Item] = []
    private var screen: NSScreen?

    /// What every toast panel calls itself, so a walk can photograph one.
    static let panelTitle = "Toast"

    /// Keep the stack from marching off the top of the screen on a capture burst.
    private let maxVisible = 5

    /// Show a toast for a freshly captured image or recording. The thumbnail is
    /// read live from the store so a recording's poster frame (generated async)
    /// pops in when it lands; a nil entry shows a generic placeholder. `onEdit`
    /// opens the capture for editing. For recordings, `onCopyVideo`/`onCopyGIF`
    /// add a Copy button whose menu re-copies the clip as an MP4 or animated GIF;
    /// pass nil (the default) for screenshots, which are already on the clipboard.
    /// `editAction` decides how the toast offers editing: `.onHover` is the
    /// pencil that appears while pointed at (Current); `.always(shortcut:)`
    /// adds a visible Edit row under the message naming the key (Next,
    /// `next-capture-toast-edit`). Pass a nil shortcut when the key is not
    /// Photonz's to promise, e.g. a Touch Bar Mac where macOS still owns it.
    ///
    /// `whileSaving` is what a recording's toast says while macOS is still
    /// closing its file (`Copying…`): `message` is only said once it is true,
    /// and a recording that never landed says so instead.
    func present(entry: CaptureEntry?, store: CaptureStore, message: String, on screen: NSScreen,
                 whileSaving: String? = nil,
                 editAction: ToastEditAction = .onHover,
                 onEdit: @escaping () -> Void,
                 onCopyVideo: (() -> Void)? = nil,
                 onCopyGIF: (() -> Void)? = nil) {
        self.screen = screen

        // Soft-cap the stack: drop the oldest before adding a new one.
        while items.count >= maxVisible, let oldest = items.last {
            remove(oldest.id, animated: false)
        }

        let panel = makePanel()
        let said = ToastSaying(entry: entry, store: store, message: message, whileSaving: whileSaving)
        let item = Item(panel: panel, capture: entry?.url, message: { said.words })
        let id = item.id

        let view = ToastView(
            entry: entry,
            store: store,
            said: said,
            editAction: editAction,
            onEdit: { [weak self] in onEdit(); self?.remove(id, animated: true) },
            onCopyVideo: onCopyVideo.map { copy in { [weak self] in copy(); self?.remove(id, animated: true) } },
            onCopyGIF: onCopyGIF.map { copy in { [weak self] in copy(); self?.remove(id, animated: true) } },
            onDismiss: { [weak self] in self?.remove(id, animated: true) },
            holdSeconds: Experiments.shared.captureToastHoldSeconds,
            fadeSeconds: Experiments.shared.captureToastFadeSeconds)
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: size)
        panel.setContentSize(size)
        panel.contentView = hosting

        items.insert(item, at: 0)

        // Place the new toast directly in the corner slot — the toast's own
        // content fades itself in (SwiftUI), and the already-present toasts
        // animate upward to make room. (We must position directly, not via the
        // window animator, which silently no-ops on these borderless panels.)
        let corner = ToastCorner.slots(for: [size], in: screen.visibleFrame)[0]
        panel.setFrame(CGRect(origin: corner, size: size), display: true)
        panel.alphaValue = 1
        AppFront.showFloating(panel, takingKeys: false)
        layout(animated: true)
    }

    // MARK: - A plain note

    /// Say one thing in the corner, with no thumbnail and nothing to press.
    ///
    /// The corner is where the app already talks about captures, and it is the
    /// only surface that works with no window open, which is exactly the
    /// situation a recording that will not open leaves you in. An alert was the
    /// other candidate and was rejected: it takes the keyboard, it has to be
    /// dismissed, and "the file you asked for is still landing" is news, not a
    /// question.
    ///
    /// `action` adds one button, for a note that has a way out. That note holds
    /// longer: it is asking for something, not just telling.
    func presentNote(title: String, detail: String, symbol: String, on screen: NSScreen,
                     action: (label: String, run: () -> Void)? = nil) {
        self.screen = screen
        #if PHOTONZ_PLAYTEST
        playtestNotesSaid.append(title)
        #endif

        while items.count >= maxVisible, let oldest = items.last {
            remove(oldest.id, animated: false)
        }

        let panel = makePanel()
        let item = Item(panel: panel, message: { title })
        let id = item.id

        let view = NoteToastView(
            title: title, detail: detail, symbol: symbol,
            action: action.map { action in
                (action.label, { [weak self] in action.run(); self?.remove(id, animated: true) })
            },
            onDismiss: { [weak self] in self?.remove(id, animated: true) },
            holdSeconds: ToastCorner.holdSeconds(offeringAButton: action != nil,
                                                 hold: Experiments.shared.captureToastHoldSeconds),
            fadeSeconds: Experiments.shared.captureToastFadeSeconds)
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: size)
        panel.setContentSize(size)
        panel.contentView = hosting

        items.insert(item, at: 0)

        let corner = ToastCorner.slots(for: [size], in: screen.visibleFrame)[0]
        panel.setFrame(CGRect(origin: corner, size: size), display: true)
        panel.alphaValue = 1
        AppFront.showFloating(panel, takingKeys: false)
        layout(animated: true)
    }

    // MARK: - Progress toast (GIF prep)

    /// Show a non-fading progress toast in the same bottom-right stack (e.g. while
    /// "Copy as GIF" re-encodes). Returns the `ToastProgress` to drive from the
    /// export loop; call `dismissProgress(_:)` when the work finishes. Unlike a
    /// capture toast, it has no auto-fade lifecycle — it lives until dismissed.
    @discardableResult
    func presentProgress(title: String, symbol: String = "wand.and.stars",
                         on screen: NSScreen) -> ToastProgress {
        self.screen = screen

        // Soft-cap the stack: drop the oldest before adding a new one.
        while items.count >= maxVisible, let oldest = items.last {
            remove(oldest.id, animated: false)
        }

        let panel = makePanel()
        let progress = ToastProgress(title: title, symbol: symbol)
        let item = Item(panel: panel, progress: progress)

        let hosting = NSHostingView(rootView: ProgressToastView(progress: progress))
        let size = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: size)
        panel.setContentSize(size)
        panel.contentView = hosting

        items.insert(item, at: 0)

        let corner = ToastCorner.slots(for: [size], in: screen.visibleFrame)[0]
        panel.setFrame(CGRect(origin: corner, size: size), display: true)
        panel.alphaValue = 1
        AppFront.showFloating(panel, takingKeys: false)
        layout(animated: true)
        return progress
    }

    #if PHOTONZ_PLAYTEST
    /// Every note the corner has put up this launch, oldest first, so a drill
    /// can fail on one that came and went between its looks.
    private(set) var playtestNotesSaid: [String] = []

    /// The panel of the newest toast, which is the one in the corner. Probe
    /// only: it is how a walk photographs the thing that just got said rather
    /// than whichever panel the window list happens to hand back first.
    var newestPanel: NSWindow? { items.first?.panel }

    /// Every line the corner is saying right now, newest first: a capture or
    /// confirmation toast's message, and a progress toast's caption. Probe-only
    /// — it is how `expectToast` asks whether the app SAID a thing, which no
    /// other step can see, because each toast is its own panel rather than
    /// anything inside a window.
    var playtestLines: [String] {
        items.compactMap { item in
            if let progress = item.progress { return progress.title }
            return item.message()
        }
    }

    /// Where each toast's glass sits, newest first, measured off the panels:
    /// its size, how far its visible edge is from the right of the screen and
    /// from the bottom of the usable screen, and the gap to the one below it.
    /// Probe only, so a walk can say the corner's numbers rather than guess.
    var playtestGeometry: String? {
        guard let screen, !items.isEmpty else { return nil }
        let vf = screen.visibleFrame
        let full = screen.frame
        let dock = vf.minY > full.minY ? "the Dock along the bottom, \(Int(vf.minY - full.minY)) pt"
            : vf.width < full.width ? "the Dock on the side" : "no Dock in the way"
        var below: CGRect?
        let parts = items.enumerated().map { index, item -> String in
            let glass = item.panel.frame.insetBy(dx: ToastCorner.shadowRoom, dy: ToastCorner.shadowRoom)
            var said = "toast \(index + 1): glass \(Int(glass.width.rounded())) x \(Int(glass.height.rounded())) pt, "
                + "\(Self.points(vf.maxX - glass.maxX)) from the right, "
                + "\(Self.points(glass.minY - vf.minY)) from the bottom"
            if let below { said += ", \(Self.points(glass.minY - below.maxY)) above the one under it" }
            below = glass
            return said
        }
        return "usable screen \(Int(vf.width)) x \(Int(vf.height)) pt with \(dock); "
            + parts.joined(separator: "; ")
    }

    private static func points(_ value: CGFloat) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded)) pt" : "\(rounded) pt"
    }
    #endif

    // MARK: - Clearing the corner for a capture

    /// Which toasts asked for earlier are still wanted (see `ToastHush`).
    private var hush = ToastHush()

    /// What work that will say something LATER takes when it starts, and hands
    /// back to `stillWanted` before it says it.
    var ticket: ToastHush.Ticket { hush.ticket }

    /// False once the corner has been cleared since `ticket` was taken: the
    /// toast it was for belongs to before the capture and is dropped.
    func stillWanted(_ ticket: ToastHush.Ticket) -> Bool { hush.stillWanted(ticket) }

    /// Take every toast down at once, hovered and progress ones included, and
    /// drop any toast already asked for that has not appeared yet. A capture
    /// shortcut calls this before its overlay, setup card or window appears,
    /// so nothing in the corner is in the picture or in the way. Instant on
    /// purpose: a fade is a few frames a freeze-frame could photograph.
    /// Takes down the toast saying this capture was copied.
    func dismissToast(forCapture url: URL) {
        guard let item = items.first(where: { $0.capture == url }) else { return }
        remove(item.id, animated: true)
    }

    func clearAll() {
        hush.clear()
        guard !items.isEmpty else { return }
        animTimer?.invalidate()
        animTimer = nil
        animStart = nil
        animMoves = []
        let cleared = items
        items = []
        for item in cleared {
            item.panel.alphaValue = 0
            item.panel.orderOut(nil)
        }
    }

    #if PHOTONZ_PLAYTEST
    /// How many toast panels are on screen right now, counted off the panels
    /// themselves rather than the list, so a panel the list forgot but the
    /// screen still shows counts.
    var visiblePanelCount: Int {
        NSApp.windows.filter { $0.title == Self.panelTitle && $0.isVisible && $0.alphaValue > 0 }.count
    }
    #endif

    /// Remove a progress toast once its work is done (or failed).
    func dismissProgress(_ progress: ToastProgress) {
        guard let item = items.first(where: { $0.progress === progress }) else { return }
        remove(item.id, animated: true)
    }

    private func remove(_ id: UUID, animated: Bool) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: idx)
        item.panel.orderOut(nil)
        layout(animated: animated)
    }

    /// Re-stack every toast from the corner upward. `animated` slides each panel
    /// from its current origin to its slot; the newest (just placed) doesn't move.
    private func layout(animated: Bool) {
        guard let screen else { return }
        let slots = ToastCorner.slots(for: items.map { $0.panel.frame.size }, in: screen.visibleFrame)
        let moves: [(panel: NSPanel, from: CGPoint, to: CGPoint)] = zip(items, slots).map { item, target in
            (item.panel, item.panel.frame.origin, target)
        }
        if animated {
            animate(moves)
        } else {
            for m in moves { m.panel.setFrameOrigin(m.to) }
        }
    }

    // MARK: - Frame animation

    // NSWindow's `.animator()` proxy doesn't move these borderless non-activating
    // panels, so we interpolate origins ourselves on a main-runloop timer.
    private var animTimer: Timer?
    private var animStart: Date?
    private var animDuration: TimeInterval = 0.32
    private var animMoves: [(panel: NSPanel, from: CGPoint, to: CGPoint)] = []

    private func animate(_ moves: [(panel: NSPanel, from: CGPoint, to: CGPoint)]) {
        animTimer?.invalidate()
        // Re-base each move on where the panel actually is right now (so a new
        // toast arriving mid-slide continues smoothly from the live position).
        animMoves = moves.map { ($0.panel, $0.panel.frame.origin, $0.to) }
        animStart = Date()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer
    }

    private func tick() {
        guard let animStart else { animTimer?.invalidate(); animTimer = nil; return }
        let raw = animDuration > 0 ? min(1, Date().timeIntervalSince(animStart) / animDuration) : 1
        let e = 1 - pow(1 - raw, 3) // easeOutCubic
        for m in animMoves {
            m.panel.setFrameOrigin(CGPoint(x: m.from.x + (m.to.x - m.from.x) * e,
                                           y: m.from.y + (m.to.y - m.from.y) * e))
        }
        if raw >= 1 {
            animTimer?.invalidate()
            animTimer = nil
            self.animStart = nil
        }
    }

    private func makePanel() -> NSPanel {
        let panel = ToastPanel(contentRect: .zero,
                               styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        // Borderless, so this is never drawn — it is how a playtest finds the
        // panel to photograph (`snapshot` looks a window up by title, and an
        // untitled one cannot be named). The corner is the whole of what a
        // capture, a copy or a save says, so an audit that cannot picture it
        // cannot show the feature at all.
        panel.title = Self.panelTitle
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return panel
    }
}

/// Observable progress for a `ProgressToastView` — the reusable model the GIF
/// export loop drives. `@MainActor` (and thus implicitly `Sendable`) so the
/// off-main exporter can hop back to update it. Fraction is clamped and
/// monotonic so out-of-order frame callbacks never make the bar jump backward.
@MainActor
@Observable
final class ToastProgress {
    /// Caption above the bar (e.g. "Preparing GIF…").
    var title: String
    /// The glyph beside the caption. It says what KIND of work this is at a
    /// glance, which matters once more than one kind uses the same corner: a
    /// wand for making a GIF out of a recording, a document for writing one.
    let symbol: String
    /// Completion in 0...1.
    private(set) var fraction: Double = 0

    init(title: String, symbol: String = "wand.and.stars") {
        self.title = title
        self.symbol = symbol
    }

    func update(fraction newValue: Double) {
        fraction = min(1, max(fraction, newValue))
    }
}

/// A toast that only says something: a glyph, a line, and the reason under it.
/// Fades itself out on the same clock a capture toast does, and stays while the
/// pointer is on it so a line can actually be read.
struct NoteToastView: View {
    let title: String
    let detail: String
    let symbol: String
    var action: (label: String, run: () -> Void)?
    let onDismiss: () -> Void
    let holdSeconds: Double
    let fadeSeconds: Double

    @State private var hovered = false
    @State private var faded = false

    var body: some View {
        HStack(alignment: .top, spacing: ToastCorner.noteSpacing) {
            ZStack {
                Circle().fill(.quaternary)
                Image(systemName: symbol)
                    .font(.system(size: ToastCorner.noteSymbol, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: ToastCorner.noteIcon, height: ToastCorner.noteIcon)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let action {
                    Button(action.label, action: action.run)
                        .controlSize(.small)
                        .padding(.top, 3)
                        .playtestControl(action.label)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(width: ToastCorner.noteWidth, alignment: .leading)
        .padding(ToastCorner.notePadding)
        .regularGlass(in: .rect(cornerRadius: ToastCorner.noteCorner))
        .padding(ToastCorner.shadowRoom) // room for the shadow so it isn't clipped, matching ToastView
        .opacity(faded && !hovered ? 0 : 1)
        .animation(.easeOut(duration: hovered ? 0.15 : fadeSeconds), value: faded || hovered)
        .playtestHover("toast note") { hovered = $0 }
        .task {
            try? await Task.sleep(for: .seconds(holdSeconds))
            faded = true
            try? await Task.sleep(for: .seconds(fadeSeconds + 0.2))
            if !hovered { onDismiss() }
        }
    }
}

/// A compact, reusable progress toast for the bottom-right stack: an icon, a
/// caption, and a determinate bar with a percentage. Used for GIF prep, but it
/// takes any `ToastProgress`, so any longer job can surface progress here.
struct ProgressToastView: View {
    var progress: ToastProgress

    var body: some View {
        HStack(spacing: ToastCorner.noteSpacing) {
            ZStack {
                Circle().fill(.quaternary)
                Image(systemName: progress.symbol)
                    .font(.system(size: ToastCorner.noteSymbol, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: ToastCorner.noteIcon, height: ToastCorner.noteIcon)

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(progress.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text("\(Int((progress.fraction * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
                    .tint(.accentColor)
            }
        }
        .frame(width: ToastCorner.progressWidth)
        .padding(ToastCorner.notePadding)
        .regularGlass(in: .rect(cornerRadius: ToastCorner.noteCorner))
        .padding(ToastCorner.shadowRoom) // room for the shadow so it isn't clipped, matching ToastView
    }
}

/// A toast never takes keyboard focus — it must not pull the key window away
/// from whatever the user is typing in (that caused stray keystrokes + beeps).
/// Mouse events (hover, Edit/Dismiss clicks) still reach it without key status.
private final class ToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// An NSMenuItem that runs a Swift closure — lets the toast build its Copy menu
/// without wiring up @objc selector targets.
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }
    @objc private func fire() { handler() }
}

/// How a capture toast offers the way into the editor.
enum ToastEditAction: Equatable {
    /// A pencil in the hover pill, plus double-click. Nothing says so on screen.
    case onHover
    /// A full-width Edit row under the message, always visible, naming the
    /// key that does the same after the toast has gone (nil: leave the key
    /// off, because the system still owns it on this Mac).
    case always(shortcut: String?)
}

/// What a capture toast says. A recording's file can still be closing when its
/// toast goes up, and its copy to the clipboard waits for the file, so until
/// it lands the toast says the copy is under way rather than done.
@MainActor
struct ToastSaying {
    let entry: CaptureEntry?
    let store: CaptureStore
    let message: String
    let whileSaving: String?

    /// Read from the store, which is observed, so the words change in place
    /// the moment the file lands.
    var state: State {
        guard whileSaving != nil, let entry else { return .done }
        if store.isSaving(entry.url) || store.isWritingVideo(entry.url) { return .underWay }
        if store.failedVideoWrites.contains(entry.url) { return .failed }
        return store.entries.contains { $0.url == entry.url } ? .done : .failed
    }

    enum State { case underWay, done, failed }

    var words: String {
        switch state {
        case .underWay: whileSaving ?? message
        case .done: message
        case .failed: entry.map { store.failedVideoWrites.contains($0.url) } == true
            ? "Video not saved" : "Recording not saved"
        }
    }

    var symbol: String {
        switch state {
        case .underWay: "arrow.down.circle"
        case .done: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        }
    }
}

/// One capture toast: the thumbnail with a "Copied to clipboard" caption,
/// Liquid Glass surface. Self-driving lifecycle (hold → fade → dismiss); hover
/// pins it open at full opacity and reveals Edit / Dismiss.
private struct ToastView: View {
    let entry: CaptureEntry?
    let store: CaptureStore
    let said: ToastSaying
    var editAction: ToastEditAction = .onHover
    var onEdit: () -> Void
    /// Non-nil only for recordings: the Copy button's menu re-copies the clip.
    var onCopyVideo: (() -> Void)?
    var onCopyGIF: (() -> Void)?
    var onDismiss: () -> Void

    /// Anchors the Copy menu so it pops from the (non-key) toast panel correctly.
    private let copyMenuAnchor = MenuAnchor.Handle()

    @State private var hovering = false
    @State private var opacity: Double = 0 // fades in on appear
    @State private var lifecycle: Task<Void, Never>?

    /// Seconds at full opacity, then seconds spent fading. Handed in by the
    /// controller so the `capture-toast-timing` feature flag can change them.
    var holdSeconds: Double = FeatureCatalog.captureToastHoldSeconds
    var fadeSeconds: Double = FeatureCatalog.captureToastFadeSeconds

    var body: some View {
        VStack(spacing: 5) {
            thumbnail
            HStack(spacing: 4) {
                Image(systemName: said.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(said.state == .done ? .green : said.state == .failed ? .orange : .secondary)
                Text(said.words)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    // Measured at the width it is drawn at: at 96 points
                    // "Copied to clipboard!" takes two lines, and a toast
                    // sized for one cut its own Edit row and shadow off.
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: Self.thumbnailSize.width)
            if case .always(let shortcut) = editAction {
                editRow(shortcut: shortcut)
            }
        }
        .padding(ToastCorner.capturePadding)
        .regularGlass(in: .rect(cornerRadius: ToastCorner.captureCorner))
        .contentShape(RoundedRectangle(cornerRadius: ToastCorner.captureCorner))
        // Double-click anywhere on the toast = Edit (same as the hover button).
        .onTapGesture(count: 2, perform: onEdit)
        .overlay(alignment: .topTrailing) { hoverControls }
        .opacity(opacity)
        .padding(ToastCorner.shadowRoom) // room for the shadow / hover controls so they aren't clipped
        .fixedSize()
        .onAppear {
            withAnimation(.easeOut(duration: 0.25)) { opacity = 1 }
            startLifecycle()
        }
        .playtestHover { hovering in
            self.hovering = hovering
            if hovering {
                lifecycle?.cancel()
                withAnimation(.easeOut(duration: 0.18)) { opacity = 1 }
            } else {
                startLifecycle()
            }
        }
        .animation(.easeOut(duration: 0.14), value: hovering)
        // A recording's toast goes up saying Copying and only says Copied once
        // macOS has closed the file, which can take seconds. Its clock starts
        // again when the words become final, so the short hold is spent on the
        // news rather than on the wait for it.
        .onChange(of: said.state) { _, state in
            guard state != .underWay, !hovering else { return }
            withAnimation(.easeOut(duration: 0.18)) { opacity = 1 }
            startLifecycle()
        }
    }

    /// The box the toast gives a capture. The picture is centred in it at
    /// whatever size `ThumbnailFit` allows, so the box never changes shape.
    /// About half what it was (user 2026-10-28: "I want the thumbnail to be
    /// about half the size if possible, the card must be a lot less
    /// obnoxiously large"), and a quarter smaller again on 2026-11-23
    /// ("a bit smaller"): 96 by 60.
    private static let thumbnailSize = ToastCorner.capturePicture

    /// The capture's thumbnail, read live from the store: screenshots show
    /// immediately; a recording's poster frame pops in when its async generation
    /// lands (a placeholder holds the slot until then). Recordings get the same
    /// play badge + duration pill as their history tiles.
    private var thumbnail: some View {
        Group {
            if let entry, case let thumbnail = store.thumbnail(for: entry), thumbnail.pixelSize != nil {
                // Same two rules as a history tile: a very wide capture is
                // cropped rather than squeezed into a sliver inside this box,
                // and a small one is shown at its own size rather than blown up.
                CaptureThumbnailImage(entry: entry, thumbnail: thumbnail,
                                      available: Self.thumbnailSize,
                                      cornerRadius: ToastCorner.capturePictureCorner, compactBadges: true,
                                      store: store)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: entry?.kind == .image ? "photo" : "film")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .clipShape(RoundedRectangle(cornerRadius: ToastCorner.capturePictureCorner))
                .overlay(RoundedRectangle(cornerRadius: ToastCorner.capturePictureCorner)
                    .strokeBorder(.primary.opacity(0.12)))
            }
        }
        .frame(width: Self.thumbnailSize.width, height: Self.thumbnailSize.height)
    }

    /// The always-visible way into the editor (`ToastEditAction.always`): a
    /// full-width pill as wide as the thumbnail, Edit at the leading end and
    /// the key at the trailing end. One row, so a first capture leads into
    /// editing without hovering, reading the Welcome window, or guessing at
    /// a double-click. Sized to the thumbnail so a longer recording message
    /// above it can never push the toast wider.
    private func editRow(shortcut: String?) -> some View {
        Button(action: onEdit) {
            // Tight gaps and one line each: the row is only as wide as the
            // 96 point picture, and wider gaps wrapped "Edit" and its key.
            HStack(spacing: 4) {
                Image(systemName: "square.and.pencil")
                Text("Edit")
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 4)
                if let shortcut {
                    Text(shortcut)
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel("Shortcut \(shortcut)")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PillActionButtonStyle(prominent: true))
        .frame(width: Self.thumbnailSize.width)
        .help(shortcut.map { "Edit (\($0))" } ?? "Edit")
    }

    @ViewBuilder
    private var hoverControls: some View {
        if hovering {
            HStack(spacing: 4) {
                // With the Edit row on screen the pencil would say it twice.
                if editAction == .onHover {
                    Button(action: onEdit) { Image(systemName: "square.and.pencil") }
                        .help("Edit")
                }
                if onCopyVideo != nil || onCopyGIF != nil {
                    Button(action: presentCopyMenu) { Image(systemName: "doc.on.doc") }
                        .help("Copy as…")
                        .background(MenuAnchor(handle: copyMenuAnchor))
                }
                Button(action: onDismiss) { Image(systemName: "xmark") }
                    .help("Dismiss")
            }
            .buttonStyle(IconActionButtonStyle(diameter: 20))
            .padding(4)
            .background(.thinMaterial, in: Capsule())
            .padding(4)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }

    /// Pop the "Copy Video / Copy GIF" menu below the Copy button. Uses an
    /// NSMenu (not a SwiftUI `Menu`) because the toast panel never becomes key.
    private func presentCopyMenu() {
        guard let anchor = copyMenuAnchor.view else { return }
        let menu = NSMenu()
        if let onCopyVideo {
            menu.addItem(ClosureMenuItem(title: "Copy Video", handler: onCopyVideo))
        }
        if let onCopyGIF {
            menu.addItem(ClosureMenuItem(title: "Copy GIF", handler: onCopyGIF))
        }
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: anchor.bounds.height + 4),
                   in: anchor)
    }

    /// A zero-cost NSView living behind the Copy button, used purely as the
    /// anchor for `NSMenu.popUp(_:at:in:)`. SwiftUI actions have no NSView of
    /// their own, and the toast panel can't become key (so a SwiftUI `Menu`
    /// would misbehave), so we bridge to AppKit for the popup.
    private struct MenuAnchor: NSViewRepresentable {
        @MainActor final class Handle { weak var view: NSView? }
        let handle: Handle
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            handle.view = view
            return view
        }
        func updateNSView(_ nsView: NSView, context: Context) { handle.view = nsView }
    }

    /// Hold at full opacity, fade out, then ask to be removed. Restarted on
    /// hover-exit; cancelled on hover-enter so the toast stays put while pointed at.
    private func startLifecycle() {
        lifecycle?.cancel()
        lifecycle = Task {
            try? await Task.sleep(for: .seconds(holdSeconds))
            if Task.isCancelled { return }
            withAnimation(.easeOut(duration: fadeSeconds)) { opacity = 0 }
            try? await Task.sleep(for: .seconds(fadeSeconds))
            if Task.isCancelled { return }
            onDismiss()
        }
    }
}
