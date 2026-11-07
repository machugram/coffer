import AppKit
import SwiftUI

/// Projects a translucent, click-through (or Esc-dismissible) live preview of a layout's zones
/// directly onto the physical target monitor so the user can see which external screen is targeted
/// and exactly where each zone/app will land on that screen.
@MainActor
final class ScreenOverlayPreviewController {
    private var panel: NSPanel?
    private var autoHideTask: Task<Void, Never>?
    private(set) var isShowingPreview = false

    /// Shows the layout's zones overlaid on `display`.
    /// If `durationSeconds` is provided (e.g., `2.0` when switching displays in the dropdown), auto-hides after that delay.
    func showPreview(
        for layout: SavedLayout,
        on display: ConnectedDisplay,
        profile: SetupProfile,
        durationSeconds: Double? = nil,
        onDismiss: (@MainActor () -> Void)? = nil
    ) {
        hidePreview()

        let frame = display.appKitFrame
        let overlayPanel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        overlayPanel.level = .statusBar
        overlayPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        overlayPanel.isOpaque = false
        overlayPanel.backgroundColor = .clear
        overlayPanel.hasShadow = false
        overlayPanel.ignoresMouseEvents = (durationSeconds != nil)
        overlayPanel.hidesOnDeactivate = false

        let host = NSHostingView(
            rootView: PhysicalScreenZonePreviewView(
                layout: layout,
                display: display,
                profile: profile,
                isInteractive: durationSeconds == nil,
                onClose: { [weak self] in
                    self?.hidePreview()
                    onDismiss?()
                }
            )
        )
        host.frame = CGRect(origin: .zero, size: frame.size)
        overlayPanel.contentView = host
        overlayPanel.setFrame(frame, display: true)
        overlayPanel.orderFrontRegardless()

        self.panel = overlayPanel
        self.isShowingPreview = true

        if let durationSeconds {
            autoHideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(durationSeconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.hidePreview()
                onDismiss?()
            }
        }
    }

    func hidePreview() {
        autoHideTask?.cancel()
        autoHideTask = nil
        if let panel {
            panel.orderOut(nil)
            panel.close()
        }
        panel = nil
        isShowingPreview = false
    }
}

private struct PhysicalScreenZonePreviewView: View {
    let layout: SavedLayout
    let display: ConnectedDisplay
    let profile: SetupProfile
    let isInteractive: Bool
    let onClose: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let usableSize = CGSize(
                width: display.usableFrame.width,
                height: display.usableFrame.height
            )
            // Offset of `usableFrame` from top-left of `fullFrame` in AX coordinates.
            let topInset = max(0, display.usableFrame.minY - display.fullFrame.minY)
            let leftInset = max(0, display.usableFrame.minX - display.fullFrame.minX)

            ZStack(alignment: .topLeading) {
                // Subtle screen border badge
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 4)
                    .background(Color.black.opacity(0.12))

                // Zones inside the usable display area
                ZStack(alignment: .topLeading) {
                    ForEach(layout.zones) { zone in
                        let assignedApp = ZonePartitionEngine.assignedApp(forZone: zone.id, in: layout)
                        let rect = CGRect(
                            x: CGFloat(zone.rect.x) * usableSize.width,
                            y: CGFloat(zone.rect.y) * usableSize.height,
                            width: CGFloat(zone.rect.width) * usableSize.width,
                            height: CGFloat(zone.rect.height) * usableSize.height
                        ).insetBy(dx: 8, dy: 8)

                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(
                                    zone.isScreenBlocked
                                        ? Color.black.opacity(0.82)
                                        : Color.accentColor.opacity(0.22)
                                )
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.85), lineWidth: 2.5)

                            VStack(spacing: 8) {
                                Text(zone.label)
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(.white)

                                if zone.isScreenBlocked {
                                    Label("Screen-Blocked Zone", systemImage: "eye.slash.fill")
                                        .font(.headline)
                                        .foregroundStyle(.white.opacity(0.9))
                                } else if let assignedApp {
                                    HStack(spacing: 6) {
                                        Image(systemName: "macwindow")
                                        Text(assignedApp.displayName)
                                            .font(.title3.weight(.semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.85)))
                                } else {
                                    Text("Unassigned")
                                        .font(.headline)
                                        .foregroundStyle(.white.opacity(0.75))
                                }

                                Text("\(Int(round(zone.rect.width * 100)))% × \(Int(round(zone.rect.height * 100)))%")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.8))
                            }
                            .padding(16)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.black.opacity(0.55))
                            )
                        }
                        .frame(width: max(0, rect.width), height: max(0, rect.height))
                        .position(x: rect.midX, y: rect.midY)
                    }
                }
                .frame(width: usableSize.width, height: usableSize.height)
                .offset(x: leftInset, y: topInset)

                // Top banner showing which physical monitor this is
                HStack(spacing: 12) {
                    Image(systemName: "display")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    Text("\(display.reference.localizedName) — '\(layout.name)' (\(profile.title))")
                        .font(.headline)
                        .foregroundStyle(.white)
                    if isInteractive {
                        Button("Hide Preview") {
                            onClose()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.white.opacity(0.25))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.black.opacity(0.78)))
                .frame(maxWidth: .infinity)
                .padding(.top, topInset + 18)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
    }
}
