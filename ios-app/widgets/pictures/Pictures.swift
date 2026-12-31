import SwiftUI

/// Only for the simulator: draws every widget at its iPhone 16 Plus size with made-up numbers, one page
/// per launch (-page 0… -night YES), so Kai can judge them. Never part of the IPA.
@main
struct Pictures: App {
    private let page = UserDefaults.standard.integer(forKey: "page")
    private let words = Words(UserDefaults.standard.string(forKey: "lang") ?? "en")
    private let night = UserDefaults.standard.bool(forKey: "night")
    private let now = Date()

    private func content(_ ending: Int, _ trend: Int, _ minutesAgo: Double = 2) -> Content {
        .glucose(Glucose(Sample.day(now, ending: ending, trend: trend, minutesAgo: minutesAgo), now: now)!)
    }

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 14) {
                switch page {
                case 0:
                    row { tile(.quiet, .small, content(112, 0)); tile(.colour, .small, content(112, 0)) }
                    row { tile(.now, .small, content(112, 0)); tile(.ring, .small, content(112, 0)) }
                    tile(.quiet, .medium, content(112, 0))
                    tile(.colour, .medium, content(112, 0))
                case 1:
                    row { tile(.card, .small, content(146, 1)); tile(.card, .small, content(62, -1)) }
                    tile(.card, .medium, content(146, 1))
                    tile(.card, .large, content(146, 1))
                case 2:
                    tile(.graph, .medium, content(214, 1))
                    row { tile(.quiet, .small, content(214, 1)); tile(.colour, .small, content(214, 1)) }
                    row { tile(.quiet, .small, content(62, -1)); tile(.colour, .small, content(50, -2)) }
                    tile(.colour, .medium, content(62, -1))
                case 3: // old: nothing here may look current
                    row { tile(.quiet, .small, content(112, 0, 14)); tile(.colour, .small, content(50, -2, 14)) }
                    row { tile(.now, .small, content(112, 0, 14)); tile(.ring, .small, content(112, 0, 90)) }
                    tile(.quiet, .medium, content(62, -1, 14))
                    tile(.card, .medium, content(112, 0, 14))
                default:
                    lock(content(112, 0)); lock(content(62, -1)); lock(content(112, 0, 14))
                    row { tile(.quiet, .small, .message(\.openApp)); tile(.colour, .small, .message(\.offline)) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: night ? 0.25 : 0.55).ignoresSafeArea())
            .preferredColorScheme(night ? .dark : .light)
        }
    }

    private func row<V: View>(@ViewBuilder _ inside: () -> V) -> some View { HStack(spacing: 24) { inside() } }

    private func tile(_ look: Look, _ size: Size, _ content: Content) -> some View { Tile(look: look, size: size, content: content, words: words) }

    private func lock(_ content: Content) -> some View {
        VStack(spacing: 8) {
            LockFace(size: .inline, content: content, words: words).font(.system(size: 17, weight: .medium))
            HStack(spacing: 24) {
                LockFace(size: .circular, content: content, words: words).frame(width: 76, height: 76).background(.white.opacity(0.15), in: Circle())
                LockFace(size: .rectangular, content: content, words: words).frame(width: 172, height: 76)
            }
        }
        .padding(12).background(Color(0x26453A), in: RoundedRectangle(cornerRadius: 20)).environment(\.colorScheme, .dark)
    }
}

private struct Tile: View {
    let look: Look, size: Size, content: Content, words: Words
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Face(look: look, size: size, content: content, words: words)
            .padding(16)
            .frame(width: size == .small ? 170 : 364, height: size == .large ? 382 : 170)
            .background(look.surface(content, Palette(night: scheme == .dark)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
