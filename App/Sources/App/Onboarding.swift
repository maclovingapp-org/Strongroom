import MaclovingOnboarding
import SwiftUI

/// First-run onboarding through the shared MaclovingOnboarding template, styled with Strongroom's own
/// fonts and colours. Three pages: what it does, the one thing to understand (no back door), how to start.
/// Strongroom needs no macOS permissions, so there is no permission page.
@MainActor
enum StrongroomOnboarding {
    static var style: OnboardingStyle {
        var s = OnboardingStyle()
        s.titleFont = Font(Typeface.nsFont(size: 26, weight: 700, width: 122))
        s.messageFont = Font(Typeface.nsFont(size: 15, weight: 420))
        s.itemTitleFont = Font(Typeface.nsFont(size: 13, weight: 620))
        s.bodyFont = Font(Typeface.nsFont(size: 13, weight: 400))
        s.noteFont = Font(Typeface.nsFont(size: 12, weight: 460))
        s.keyFont = Font(Typeface.nsFont(size: 17, weight: 560, width: 110))
        s.primaryText = Palette.ink
        s.secondaryText = Palette.ink2
        s.accent = Palette.brassText
        s.groupBackground = Palette.raised
        s.separator = Palette.rule
        s.cornerRadius = Radius.panel
        s.background = AnyView(Palette.ground)
        s.primaryButton = OnboardingButtonStyle(SRButtonStyle(kind: .primary))
        s.secondaryButton = OnboardingButtonStyle(SRButtonStyle(kind: .secondary))
        return s
    }

    @OnboardingBuilder
    static func pages() -> [OnboardingPage] {
        OnboardingPage.welcome(
            title: "Welcome to Strongroom",
            message: "Strongroom keeps private files in encrypted vaults. A vault is an ordinary folder, so it can live on this Mac, an external disk or a cloud folder.",
            items: [
                OnboardingItem(symbol: "lock", title: "Only your password opens it", detail: "Or Touch ID on this Mac, if you turn it on."),
                OnboardingItem(symbol: "iphone.and.arrow.forward", title: "Opens in Cryptomator too", detail: "The same vault works in Cryptomator on iPhone, Android, Windows and Linux."),
                OnboardingItem(symbol: "network.slash", title: "Nothing leaves this Mac", detail: "No account, no server, no tracking."),
            ]
        ) {
            OnboardingDoor()
        }
        OnboardingPage.custom(id: "no-back-door", title: "There is no back door",
                              message: "Three things to know before your first vault.") {
            NoBackDoorList()
        }
        OnboardingPage.done(
            title: "Make your first vault",
            message: "Choose New Vault, give it a name and a place, and pick a password. Or open a vault you already have.",
            items: [
                OnboardingItem(symbol: "plus.square", title: "New Vault", detail: "File › New Vault (⌥⌘N)"),
                OnboardingItem(symbol: "folder", title: "Open Existing Vault", detail: "File › Open Existing Vault (⌘O)"),
                OnboardingItem(symbol: "lock", title: "Lock", detail: "⌘L. Vaults also lock on sleep and after 15 idle minutes."),
            ],
            finishTitle: "Open Strongroom"
        )
    }

    static func showIfNeeded() {
        MaclovingOnboarding.showIfNeeded(style: style) { pages() }
    }

    static func show() {
        MaclovingOnboarding.show(style: style) { pages() }
    }
}

/// The door from the app's locked state, its bolts sliding open once.
private struct OnboardingDoor: View {
    @State private var locked = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DoorGraphic(locked: locked, size: 72)
            .padding(.vertical, Space.s)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Radius.panel).fill(Palette.plate))
            .task {
                guard !reduceMotion else { return }
                try? await Task.sleep(for: .milliseconds(700))
                withAnimation(Motion.bolts) { locked = false }
            }
            .accessibilityHidden(true)
    }
}

private struct NoBackDoorList: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            row(.key, "Keep the recovery key",
                "Strongroom shows it once when you make a vault. Without the password and the recovery key, nobody can open the vault, not even Macloving.")
            row(.openExternal, "Opened files are decrypted copies",
                "Strongroom removes them when you are done or the vault locks. The app you open a file with may keep its own recent-files list or autosaves.")
            row(.trash, "Originals are not shredded",
                "After adding files you can move the originals to the Trash. On a solid-state disk no app can promise a secure delete.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ glyph: Glyph, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            GlyphView(glyph: glyph, size: 20, color: Palette.brassText).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).textStyle(.bodyStrong).foregroundStyle(Palette.ink)
                Text(detail).textStyle(.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
