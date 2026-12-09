import AppKit
import SwiftUI

/// Describes a single dark privacy/focus shield rectangle in AppKit screen coordinates.
struct ScreenBlockRegion: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var appKitFrame: CGRect
    var opacity: Double
}

/// Pure planner that computes which screen regions should be covered when Screen Blocking is active.
enum ScreenBlockPlanner {
    static func plannedRegions(
        for layout: SavedLayout,
        profile: SetupProfile,
        connectedDisplays: [ConnectedDisplay]
    ) -> [ScreenBlockRegion] {
        guard !connectedDisplays.isEmpty else { return [] }

        let targetDisplay = DisplayGeometry.resolveDisplay(
            for: layout,
            profile: profile,
            connected: connectedDisplays
        ) ?? DisplayGeometry.mainDisplay(in: connectedDisplays) ?? connectedDisplays.first!

        let settings = layout.effectiveScreenBlocking
        let opacity = min(1.0, max(0.5, settings.shieldOpacity))
        var regions: [ScreenBlockRegion] = []

        // 1) Block non-target connected displays if enabled.
        if settings.blockOtherDisplays {
            for display in connectedDisplays where display.id != targetDisplay.id {
                regions.append(
                    ScreenBlockRegion(
                        id: "display-\(display.id)",
                        title: "Screen blocked — \(display.reference.localizedName)",
                        subtitle: "Focus shield active for '\(layout.name)' (\(profile.shortTitle) setup)",
                        appKitFrame: display.appKitFrame,
                        opacity: opacity
                    )
                )
            }
        }

        // 2) Block any zone explicitly marked as `isScreenBlocked` on the target display.
        for zone in layout.zones where zone.isScreenBlocked {
            let appKitRect = appKitRect(forNormalizedZone: zone.rect, on: targetDisplay)
            regions.append(
                ScreenBlockRegion(
                    id: "zone-\(zone.id)",
                    title: "Blocked zone — \(zone.label)",
                    subtitle: "Privacy / focus shield ('\(layout.name)')",
                    appKitFrame: appKitRect,
                    opacity: opacity
                )
            )
        }

        // 3) If the user explicitly clicked "Toggle Screen Blocking" and neither flag was set yet,
        //    shield non-target displays if multiple monitors exist, else shield unassigned zones on the target display.
        if regions.isEmpty {
            let otherDisplays = connectedDisplays.filter { $0.id != targetDisplay.id }
            if !otherDisplays.isEmpty {
                for display in otherDisplays {
                    regions.append(
                        ScreenBlockRegion(
                            id: "display-\(display.id)",
                            title: "Screen blocked — \(display.reference.localizedName)",
                            subtitle: "Secondary display shielded",
                            appKitFrame: display.appKitFrame,
                            opacity: opacity
                        )
                    )
                }
            } else {
                let assignedZoneIDs = Set(layout.assignments.map(\.zoneID))
                let unassignedZones = layout.zones.filter { !assignedZoneIDs.contains($0.id) }
                for zone in unassignedZones {
                    regions.append(
                        ScreenBlockRegion(
                            id: "unassigned-\(zone.id)",
                            title: "Blocked zone — \(zone.label)",
                            subtitle: "Unassigned zone shielded",
                            appKitFrame: appKitRect(forNormalizedZone: zone.rect, on: targetDisplay),
                            opacity: opacity
                        )
                    )
                }
            }
        }

        return regions
    }

    private static func appKitRect(forNormalizedZone rect: NormalizedRect, on display: ConnectedDisplay) -> CGRect {
        // Convert normalized top-left zone rect inside `usableFrame` back into AppKit bottom-left coordinates.
        let usableAX = display.usableFrame
        let fullAX = display.fullFrame
        let fullAppKit = display.appKitFrame

        let axZone = DisplayGeometry.screenRect(for: rect, in: usableAX)
        let offsetX = axZone.minX - fullAX.minX
        let offsetYFromTop = axZone.minY - fullAX.minY
        let appKitY = fullAppKit.maxY - offsetYFromTop - axZone.height

        return CGRect(
            x: fullAppKit.minX + offsetX,
            y: appKitY,
            width: axZone.width,
            height: axZone.height
        )
    }
}

/// Controller that presents and dismisses borderless dark `NSPanel` shields for Screen Blocking.
@MainActor
final class ScreenBlockerController {
    private var panels: [NSPanel] = []
    private(set) var activeRegions: [ScreenBlockRegion] = []

    var isBlockingActive: Bool {
        !panels.isEmpty
    }

    func activate(regions: [ScreenBlockRegion], onDismissRequest: @escaping @MainActor () -> Void) {
        deactivate()
        guard !regions.isEmpty else { return }
        activeRegions = regions

        for region in regions {
            let panel = ShieldPanel(
                contentRect: region.appKitFrame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.onEscapePressed = onDismissRequest

            let host = NSHostingView(
                rootView: ScreenShieldOverlayView(
                    region: region,
                    onUnblockAll: onDismissRequest
                )
            )
            host.frame = CGRect(origin: .zero, size: region.appKitFrame.size)
            panel.contentView = host
            panel.setFrame(region.appKitFrame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }

    func deactivate() {
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels.removeAll()
        activeRegions.removeAll()
    }
}

private final class ShieldPanel: NSPanel {
    var onEscapePressed: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscapePressed?()
        } else {
            super.keyDown(with: event)
        }
    }
}

private struct ScreenShieldOverlayView: View {
    let region: ScreenBlockRegion
    let onUnblockAll: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.black.opacity(region.opacity))

            VStack(spacing: 10) {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.75))

                Text(region.title)
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.9))

                Text(region.subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))

                Button("Unblock screen") {
                    onUnblockAll()
                }
                .buttonStyle(.borderedProminent)
                .tint(.white.opacity(0.22))
                .padding(.top, 4)
            }
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}
