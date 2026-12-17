import AppKit
import QuartzCore

/// A small pill under the menu bar that names the gesture that just fired,
/// so it is clear it registered without looking for the menu bar icon.
final class HUD {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let picture = NSImageView()
    private static let pictureSize: CGFloat = 26
    private var showing = 0

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let glass = NSVisualEffectView()
        glass.material = .hudWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 20
        glass.layer?.masksToBounds = true
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .labelColor
        picture.contentTintColor = .labelColor
        picture.setAccessibilityElement(false)
        let row = NSStackView(views: [picture, label])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(row)
        NSLayoutConstraint.activate([
            picture.widthAnchor.constraint(equalToConstant: Self.pictureSize),
            picture.heightAnchor.constraint(equalToConstant: Self.pictureSize),
            row.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 18),
            row.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -18),
            row.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
        ])
        panel.contentView = glass
    }

    /// Arrives quickly, dropping a few points into place, and leaves slowly. `sign` puts that sign's picture before the words.
    func show(_ text: String, sign: Pose? = nil, linger: Double = 1.3) {
        guard let screen = NSScreen.main else { return }
        label.stringValue = text
        picture.image = sign.map { PoseGlyph.image($0, size: Self.pictureSize) }
        picture.isHidden = sign == nil
        let size = NSSize(width: label.intrinsicContentSize.width + 36 + (sign == nil ? 0 : Self.pictureSize + 8), height: 40)
        let area = screen.visibleFrame
        let rest = NSRect(x: area.midX - size.width / 2, y: area.maxY - size.height - 14, width: size.width, height: size.height)
        let travel: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 10

        showing += 1
        let this = showing
        // The pill is sight only; say it for VoiceOver too.
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: sign.map { text.contains($0.name) ? text : "\($0.name): \(text)" } ?? text,
            .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
        panel.setFrame(rest.offsetBy(dx: 0, dy: travel), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(rest, display: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + linger) {
            // A newer message has taken the pill over.
            guard this == self.showing else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.7
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.panel.animator().alphaValue = 0
                self.panel.animator().setFrame(rest.offsetBy(dx: 0, dy: travel * 0.6), display: true)
            }) {
                if this == self.showing { self.panel.orderOut(nil) }
            }
        }
    }
}
