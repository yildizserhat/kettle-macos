import SwiftUI

/// The menu bar icon: a kettle (template image, so macOS tints it to match the menu bar). At launch it puffs
/// steam twice and settles; while a task runs it keeps steaming. Paused, failed and keeping-awake states use
/// SF Symbols. With Reduce Motion on, nothing moves: a running task shows still steam.
struct MenuBarLabel: View {
    let appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Current steam phase (0..<1), or nil for a plain kettle.
    @State private var steam: Double?
    @State private var isWelcoming = true

    private static let frame: Duration = .milliseconds(66)
    private static let framesPerPuff = 18          // ≈ 1.2 s per puff
    private static let welcomePuffs = 2

    var body: some View {
        let status = appState.menuBarStatus
        let showsKettle = isWelcoming || status == .idle || status == .running
        Group {
            if showsKettle {
                Image(nsImage: KettleGlyph.image(steam: steam))
            } else {
                Image(systemName: status.symbolName)
            }
        }
        .accessibilityLabel(status.accessibilityLabel)
        .task(id: status == .running) { await animate(running: status == .running) }
    }

    private func animate(running: Bool) async {
        defer { isWelcoming = false }
        if reduceMotion {
            steam = running ? 0.35 : nil
            return
        }
        let frames = running ? Int.max : (isWelcoming ? Self.welcomePuffs * Self.framesPerPuff : 0)
        var index = 0
        while index < frames, !Task.isCancelled {
            steam = Double(index % Self.framesPerPuff) / Double(Self.framesPerPuff)
            try? await Task.sleep(for: Self.frame)
            index += 1
        }
        if !Task.isCancelled { steam = nil }
    }
}
