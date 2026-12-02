import AppKit
import SwiftUI

/// A one-pixel, high-quality RGB reduction uses the real cover, not the placeholder seed.
private func averageCoverColor(_ image: NSImage?) -> Color {
    guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let space = CGColorSpace(name: CGColorSpace.sRGB) else { return .clear }
    var pixel = [UInt8](repeating: 0, count: 4)
    let ok = pixel.withUnsafeMutableBytes { bytes in
        guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
            bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return true
    }
    guard ok, pixel[3] != 0 else { return .clear }
    let alpha = Double(pixel[3])
    return Color(.sRGB, red: Double(pixel[0])/alpha, green: Double(pixel[1])/alpha, blue: Double(pixel[2])/alpha)
}

struct PlayerSurface: View {
    let image: NSImage?
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var tint = Color.clear

    var body: some View {
        ZStack {
            if opaque || contrast == .increased {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle().fill(.regularMaterial)
                tint.opacity(0.11)
            }
        }
        .onChange(of: image.map(ObjectIdentifier.init), initial: true) {
            let color = averageCoverColor(image)
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) { tint = color }
        }
        .accessibilityHidden(true)
    }
}

struct PlayerTransport: View {
    @EnvironmentObject private var playback: PlaybackCoordinator
    let snapshot: NowPlayingSnapshot
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 3 : 8) {
            if snapshot.isPodcast {
                IconButton(systemName: "gobackward.15", help: L("Назад на 15 секунд", "Back 15 seconds"), size: 26) { playback.skip(-15) }
            } else {
                if !compact {
                    IconButton(systemName: playback.shuffleEnabled ? "shuffle.circle.fill" : "shuffle",
                        help: L("Перемешать очередь", "Shuffle queue"), size: 26,
                        accent: playback.shuffleEnabled ? Theme.musicAccent : nil) { playback.toggleShuffle() }
                    .accessibilityValue(playback.shuffleEnabled ? L("Вкл.", "On") : L("Выкл.", "Off"))
                }
                IconButton(systemName: "backward.fill", help: L("Предыдущий трек", "Previous track"), size: 26) { playback.previous() }
            }
            Button { playback.toggle() } label: {
                Image(systemName: snapshot.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: compact ? 12 : 14, weight: .bold)).foregroundStyle(.white)
                    .frame(width: compact ? 30 : 34, height: compact ? 30 : 34)
                    .background(snapshot.source.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .help(snapshot.isPlaying ? L("Пауза", "Pause") : L("Играть", "Play"))
            .accessibilityLabel(snapshot.isPlaying ? L("Пауза", "Pause") : L("Играть", "Play"))
            if snapshot.isPodcast {
                IconButton(systemName: "goforward.30", help: L("Вперёд на 30 секунд", "Forward 30 seconds"), size: 26) { playback.skip(30) }
                if !playback.queue.upNext.isEmpty && !compact {
                    IconButton(systemName: "forward.end.fill", help: L("Далее в очереди", "Next in queue"), size: 26) { playback.next() }
                }
                rateMenu
            } else {
                IconButton(systemName: "forward.fill", help: L("Следующий трек", "Next track"), size: 26) { playback.next() }
                if !compact {
                    IconButton(systemName: playback.repeatMode == "one" ? "repeat.1" : "repeat",
                        help: L("Повтор", "Repeat"), size: 26,
                        accent: playback.repeatMode == "off" ? nil : Theme.musicAccent) { playback.cycleRepeat() }
                        .accessibilityValue(playback.repeatMode == "one" ? L("Один трек", "One track") :
                            playback.repeatMode == "all" ? L("Вся очередь", "Whole queue") : L("Выкл.", "Off"))
                }
            }
        }
    }

    private func speed(_ rate: Double) -> String { rate.formatted(.number.precision(.fractionLength(0...2))) + "×" }

    private var rateMenu: some View {
        Menu {
            ForEach([0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                Button { playback.setPlaybackRate(rate) } label: {
                    if playback.playbackRate == rate { Label(speed(rate), systemImage: "checkmark") }
                    else { Text(speed(rate)) }
                }.monospacedDigit()
            }
        } label: { Text(speed(playback.playbackRate)).monospacedDigit().font(.caption.bold()).fixedSize() }
        .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel(L("Скорость воспроизведения", "Playback speed"))
        .accessibilityValue(speed(playback.playbackRate))
        .help(L("Скорость воспроизведения", "Playback speed"))
    }
}
