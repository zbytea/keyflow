import AppKit
import SwiftUI

/// A single, in-memory playback session owned by the floating window.
@MainActor
final class FloatPlayer: ObservableObject {
    struct Edit: Identifiable {
        let id: Int
        let patch: Patch
        var bytes: Int { patch.before.utf8.count + patch.after.utf8.count + patch.rows.count * 96 }
    }

    @Published private(set) var folder: URL?
    @Published private(set) var status: WatchStatus = .idle
    @Published private(set) var patch: Patch?
    @Published private(set) var history: [Edit] = []
    @Published private(set) var pending: [Edit] = []
    @Published private(set) var step = 0
    @Published private(set) var revision = 0
    @Published private(set) var paused = false
    @Published private(set) var showingDemo = false
    @Published var speed = 1.0
    @Published var browsing = false { didSet { schedule() } }
    var playing: Bool { step < (patch?.steps ?? 0) }
    var canMarkRead: Bool { !pending.isEmpty || (playing && !showingDemo) }

    private var watcher: Watcher?
    private var serial = 0
    private var timer: Timer?
    private var last = 0.0, fraction = 0.0, advanceAt = 0.0

    deinit { timer?.invalidate(); watcher?.stop() }

    func watch(_ url: URL) {
        guard folder != url || status.warning else { return }
        stop()
        folder = url
        status = .scanning
        let observer = Watcher()
        watcher = observer
        observer.start(url, status: { [weak self, weak observer] state in
            DispatchQueue.main.async {
                guard let self, let observer, self.watcher === observer else { return }
                self.status = state
            }
        }, output: { [weak self, weak observer] edit in
            DispatchQueue.main.async {
                guard let self, let observer, self.watcher === observer else { return }
                self.receive(edit)
            }
        })
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        timer?.invalidate()
        timer = nil
        history.removeAll()
        pending.removeAll()
        patch = nil
        step = 0
        revision += 1
        advanceAt = 0
        paused = false
        showingDemo = false
        browsing = false
        status = .idle
        folder = nil
    }

    private func receive(_ patch: Patch) {
        serial += 1
        let edit = Edit(id: serial, patch: patch)
        history.insert(edit, at: 0)
        // The queue only keeps entries still accessible in History.
        var bytes = history.reduce(0) { $0 + $1.bytes }
        while history.count > 64 || (history.count > 1 && bytes > 16 * 1024 * 1024) {
            let old = history.removeLast()
            bytes -= old.bytes
            if pending.first?.id == old.id { pending.removeFirst() }
        }
        if !browsing && (showingDemo || (!paused && !playing && pending.isEmpty)) {
            play(patch)
        } else {
            pending.append(edit)
            if timer == nil { schedule() }
        }
    }

    func demo() { play(.demo, demo: true) }

    private func play(_ item: Patch, demo: Bool = false, complete: Bool = false) {
        revision += 1
        patch = item
        step = complete ? item.steps : 0
        fraction = 0
        advanceAt = 0
        showingDemo = demo
        paused = false
        browsing = false
    }

    func replay() {
        if let patch { play(patch, demo: showingDemo) }
    }

    func select(_ edit: Edit) {
        pending.removeAll { $0.id == edit.id }
        play(edit.patch)
    }

    func toggle() {
        paused.toggle()
        schedule()
    }

    func markRead() {
        guard let latest = history.first else { return }
        let keepPaused = paused
        pending.removeAll()
        play(latest.patch, complete: true)
        paused = keepPaused
    }

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard !paused, !browsing, playing || !pending.isEmpty else { return }
        last = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if playing, let patch {
            fraction += min(now - last, 0.1) * max(55, Double(patch.steps) / 7) * speed
            last = now
            let amount = Int(fraction)
            fraction -= Double(amount)
            if amount > 0 { step = min(patch.steps, step + amount) }
            if playing { return }
            advanceAt = now + 0.3
        }
        if pending.isEmpty { timer?.invalidate(); timer = nil }
        else if now >= advanceAt { play(pending.removeFirst().patch) }
    }
}

@MainActor
struct FloatView: View {
    @ObservedObject var player: FloatPlayer
    let close: () -> Void
    let choose: () -> Void
    let follow: () -> Void
    let automatic: Bool
    @State private var speeds = false
    private let divider = Theme.text.opacity(0.09)
    private var state: String {
        if player.showingDemo { return "Demo" }
        return player.paused ? "Paused" : player.status.rawValue
    }

    private func tool(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .frame(width: 23, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label).help(label)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Circle().fill(player.status.warning || player.paused ? Theme.warning : Theme.mint)
                .frame(width: 6, height: 6).help(state)
            Text(player.folder?.lastPathComponent ?? "Keyflow")
                .font(.system(size: 12, weight: .semibold)).truncationMode(.middle)
                .help(player.folder?.path ?? "Keyflow")
            if !player.pending.isEmpty {
                Text(String(player.pending.count)).font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 5).frame(height: 15)
                    .foregroundStyle(Theme.canvas).background(Capsule().fill(Theme.mint))
            }
            Spacer(minLength: 0)
            Text(state).font(.system(size: 10)).foregroundStyle(Theme.muted).layoutPriority(-1)
            Button(action: follow) {
                HStack(spacing: 3) {
                    Image(systemName: "link")
                    Text("Codex")
                }.font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6).frame(height: 20)
                    .foregroundStyle(automatic ? Theme.mint : Theme.muted)
                    .background(RoundedRectangle(cornerRadius: 6).fill(automatic ? Theme.mint.opacity(0.12) : divider))
            }.buttonStyle(.plain).help(automatic ? "Following Codex" : "Follow Codex project")
            tool("xmark", "Close Keyflow", action: close)
        }.padding(.leading, 11).padding(.trailing, 5).frame(height: 31)
    }

    @ViewBuilder
    private func counts(_ patch: Patch) -> some View {
        #if SNAPSHOT_LABEL
        if let label = patch.snapshotLabel {
            Text(label).foregroundStyle(Theme.muted)
        } else { delta(patch) }
        #else
        delta(patch)
        #endif
    }

    private func delta(_ patch: Patch) -> some View {
        HStack(spacing: 5) {
            Text("+\(patch.plus)").foregroundStyle(Theme.mint)
            Text("−\(patch.minus)").foregroundStyle(Theme.deletion)
        }.font(.system(size: 10, design: .monospaced))
    }

    private var history: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(player.history) { item in
                    Button {
                        player.select(item)
                    } label: {
                        HStack {
                            Image(systemName: "play.fill").font(.system(size: 8)).foregroundStyle(Theme.mint)
                            Text(item.patch.path).truncationMode(.middle)
                            Spacer(minLength: 2)
                            counts(item.patch)
                        }.font(.system(size: 11)).padding(.horizontal, 11)
                            .frame(height: 26).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.patch.path)
                }
            }
        }
    }

    @ViewBuilder
    private func stage(mini: Bool) -> some View {
        if player.browsing {
            history
        } else if let patch = player.patch {
            HStack(spacing: 5) {
                Text(patch.path).truncationMode(.middle).help(patch.path)
                Spacer(minLength: 3)
                if patch.clipped { Text("Truncated").foregroundStyle(Theme.muted) }
                counts(patch)
            }.font(.system(size: 10, weight: .medium)).padding(.horizontal, 10).frame(height: 21)
            divider.frame(height: 1)
            CodeView(patch: patch, id: player.revision, step: player.step, paused: player.paused, mini: mini)
                .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        } else {
            WaitingView(comment: player.folder == nil ? "Choose a project or play demo" : player.status.comment, mini: mini)
        }
    }

    private func rate(_ speed: Double) -> String { speed == 0.5 ? "0.5×" : "\(Int(speed))×" }

    private var footer: some View {
        HStack(spacing: 1) {
            tool("folder", "Choose project", action: choose)
            tool("arrow.counterclockwise", "Replay", action: player.replay).disabled(player.patch == nil)
            tool(player.paused ? "play.fill" : "pause.fill", player.paused ? "Play" : "Pause", action: player.toggle)
                .disabled(player.browsing || (player.folder == nil && !player.playing))
            if player.history.isEmpty {
                Button("Play demo", action: player.demo).buttonStyle(.plain).padding(.horizontal, 4)
            } else {
                Button(player.browsing ? "Back" : "History") { player.browsing.toggle() }
                    .buttonStyle(.plain).padding(.horizontal, 4)
            }
            Spacer(minLength: 0)
            tool("checkmark.circle", "Mark all as read", action: player.markRead).disabled(!player.canMarkRead)
            Button { speeds.toggle() } label: {
                HStack(spacing: 3) {
                    Text(rate(player.speed)).monospacedDigit()
                    Image(systemName: "chevron.up").font(.system(size: 7, weight: .bold))
                }.frame(width: 46, height: 21).foregroundStyle(Theme.mint)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.mint.opacity(0.12)))
            }.buttonStyle(.plain).help("Playback speed")
        }.font(.system(size: 11, weight: .medium))
            .padding(.leading, 6).padding(.trailing, 16).frame(height: 31)
    }

    private var speedMenu: some View {
        VStack(spacing: 0) {
            ForEach([4.0, 2.0, 1.0, 0.5], id: \.self) { speed in
                Button {
                    player.speed = speed
                    speeds = false
                } label: {
                    HStack {
                        Image(systemName: "checkmark").opacity(speed == player.speed ? 1 : 0)
                        Text(rate(speed)).monospacedDigit()
                        Spacer(minLength: 0)
                    }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 7)
                        .frame(width: 64, height: 23).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(4).background(RoundedRectangle(cornerRadius: 9).fill(Theme.menu))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(divider))
            .shadow(color: Theme.shadow.opacity(0.5), radius: 8, y: 3)
    }

    var body: some View {
        GeometryReader { size in
            VStack(spacing: 0) {
                header
                divider.frame(height: 1)
                VStack(spacing: 0) { stage(mini: size.size.width < 440 || size.size.height < 280) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas).clipped()
                GeometryReader { bar in
                    divider
                    if player.playing, let patch = player.patch {
                        Theme.mint.frame(width: bar.size.width * CGFloat(player.step) / CGFloat(max(1, patch.steps)))
                    }
                }.frame(height: 1)
                footer
            }.lineLimit(1).background(Theme.chrome)
                .overlay(alignment: .bottomTrailing) { ResizeGrip().frame(width: 16, height: 16) }
                .overlay(alignment: .bottomTrailing) {
                    if speeds {
                        Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { speeds = false }
                        speedMenu.padding(.trailing, 10).padding(.bottom, 31)
                    }
                }.foregroundStyle(Theme.text)
        }.ignoresSafeArea().onChange(of: player.folder) { _ in speeds = false }
    }
}
