import Foundation

enum LayoutValidationError: Error, Equatable, LocalizedError, Sendable {
    case unsupportedSchemaVersion(Int)
    case emptyLayoutID
    case duplicateLayoutID(String)
    case emptyLayoutName
    case noZones
    case duplicateZoneID(String)
    case nonPositiveZoneSize(zoneID: String)
    case zoneOutOfBounds(zoneID: String)
    case overlappingZones(firstZoneID: String, secondZoneID: String)
    case incompleteDisplayCoverage(uncoveredPointX: Double, uncoveredPointY: Double)
    case assignmentReferencesUnknownZone(zoneID: String)
    case multipleAppsInSameZone(zoneID: String)
    case duplicateAppAssignment(bundleIdentifier: String)
    case emptyBundleIdentifier(zoneID: String)

    var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version):
            return "Unsupported layout schema version \(version)."
        case .emptyLayoutID:
            return "Layout ID cannot be empty."
        case .duplicateLayoutID(let id):
            return "Duplicate layout ID '\(id)'."
        case .emptyLayoutName:
            return "Layout name cannot be empty."
        case .noZones:
            return "A layout must contain at least one zone."
        case .duplicateZoneID(let id):
            return "Duplicate zone ID '\(id)'."
        case .nonPositiveZoneSize(let id):
            return "Zone '\(id)' must have positive width and height."
        case .zoneOutOfBounds(let id):
            return "Zone '\(id)' extends outside the usable display area (0...1)."
        case .overlappingZones(let a, let b):
            return "Zones '\(a)' and '\(b)' overlap. Zones must form a gapless partition."
        case .incompleteDisplayCoverage:
            return "Zones do not cover the full usable display area (gaps detected)."
        case .assignmentReferencesUnknownZone(let id):
            return "App assignment references unknown zone '\(id)'."
        case .multipleAppsInSameZone(let id):
            return "Zone '\(id)' has more than one assigned app."
        case .duplicateAppAssignment(let bundleID):
            return "App '\(bundleID)' is assigned to more than one zone in this layout."
        case .emptyBundleIdentifier(let zoneID):
            return "Assigned app in zone '\(zoneID)' is missing a bundle identifier."
        }
    }
}

enum LayoutValidator {
    /// Floating-point tolerance for normalized geometry (`0...1`).
    static let epsilon = 1e-6

    static func validate(_ layout: SavedLayout) throws {
        guard layout.schemaVersion == CofferSchema.currentVersion else {
            throw LayoutValidationError.unsupportedSchemaVersion(layout.schemaVersion)
        }
        guard !layout.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LayoutValidationError.emptyLayoutID
        }
        guard !layout.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LayoutValidationError.emptyLayoutName
        }
        guard !layout.zones.isEmpty else {
            throw LayoutValidationError.noZones
        }

        try validateZones(layout.zones)
        try validateAssignments(layout.assignments, zones: layout.zones)

        if let slices = layout.secondaryScreenSlices {
            for slice in slices {
                try validateZones(slice.zones)
                try validateAssignments(slice.assignments, zones: slice.zones)
            }
        }
    }

    static func validateConfig(_ config: CofferConfig) throws {
        guard config.schemaVersion == CofferSchema.currentVersion else {
            throw LayoutValidationError.unsupportedSchemaVersion(config.schemaVersion)
        }
    }

    static func validateZones(_ zones: [LayoutZone]) throws {
        var seenIDs = Set<String>()
        for zone in zones {
            let trimmed = zone.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw LayoutValidationError.duplicateZoneID("")
            }
            guard seenIDs.insert(zone.id).inserted else {
                throw LayoutValidationError.duplicateZoneID(zone.id)
            }

            let r = zone.rect
            guard r.width > epsilon, r.height > epsilon,
                  r.x.isFinite, r.y.isFinite, r.width.isFinite, r.height.isFinite else {
                throw LayoutValidationError.nonPositiveZoneSize(zoneID: zone.id)
            }
            guard r.minX >= -epsilon,
                  r.minY >= -epsilon,
                  r.maxX <= 1.0 + epsilon,
                  r.maxY <= 1.0 + epsilon else {
                throw LayoutValidationError.zoneOutOfBounds(zoneID: zone.id)
            }
        }

        // Pairwise overlap check (interior intersection > epsilon in both axes).
        for i in 0..<zones.count {
            for j in (i + 1)..<zones.count {
                if rectanglesOverlap(zones[i].rect, zones[j].rect) {
                    throw LayoutValidationError.overlappingZones(
                        firstZoneID: zones[i].id,
                        secondZoneID: zones[j].id
                    )
                }
            }
        }

        // Exact gapless partition check over the induced coordinate grid on [0, 1] × [0, 1].
        try validateFullCoverage(zones.map(\.rect))
    }

    static func validateAssignments(_ assignments: [AppAssignment], zones: [LayoutZone]) throws {
        let validZoneIDs = Set(zones.map(\.id))
        var occupiedZones = Set<String>()
        var assignmentsByBundle: [String: [AppAssignment]] = [:]

        for assignment in assignments {
            guard validZoneIDs.contains(assignment.zoneID) else {
                throw LayoutValidationError.assignmentReferencesUnknownZone(zoneID: assignment.zoneID)
            }
            guard occupiedZones.insert(assignment.zoneID).inserted else {
                throw LayoutValidationError.multipleAppsInSameZone(zoneID: assignment.zoneID)
            }

            let bundleID = assignment.app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleID.isEmpty else {
                throw LayoutValidationError.emptyBundleIdentifier(zoneID: assignment.zoneID)
            }
            let normalizedBundleID = bundleID.lowercased()
            assignmentsByBundle[normalizedBundleID, default: []].append(assignment)
        }

        // One app may occupy multiple zones only when every assignment for that app has a distinct non-empty `windowTitleHint`.
        for (_, group) in assignmentsByBundle where group.count > 1 {
            let bundleID = group[0].app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            var seenHints = Set<String>()
            for item in group {
                guard let rawHint = item.windowTitleHint?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawHint.isEmpty else {
                    throw LayoutValidationError.duplicateAppAssignment(bundleIdentifier: bundleID)
                }
                guard seenHints.insert(rawHint.lowercased()).inserted else {
                    throw LayoutValidationError.duplicateAppAssignment(bundleIdentifier: bundleID)
                }
            }
        }
    }

    private static func rectanglesOverlap(_ a: NormalizedRect, _ b: NormalizedRect) -> Bool {
        let overlapWidth = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let overlapHeight = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlapWidth > epsilon && overlapHeight > epsilon
    }

    private static func validateFullCoverage(_ rects: [NormalizedRect]) throws {
        let totalArea = rects.reduce(0.0) { $0 + $1.area }
        if abs(totalArea - 1.0) > 1e-4 {
            // Find a concrete uncovered sample point if possible, else report (0, 0).
            if let point = firstUncoveredMidpoint(rects) {
                throw LayoutValidationError.incompleteDisplayCoverage(
                    uncoveredPointX: point.x,
                    uncoveredPointY: point.y
                )
            }
            throw LayoutValidationError.incompleteDisplayCoverage(uncoveredPointX: 0, uncoveredPointY: 0)
        }

        if let point = firstUncoveredMidpoint(rects) {
            throw LayoutValidationError.incompleteDisplayCoverage(
                uncoveredPointX: point.x,
                uncoveredPointY: point.y
            )
        }
    }

    private static func firstUncoveredMidpoint(_ rects: [NormalizedRect]) -> (x: Double, y: Double)? {
        let xs = deduplicatedSortedCoordinates([0.0, 1.0] + rects.flatMap { [clamp01($0.minX), clamp01($0.maxX)] })
        let ys = deduplicatedSortedCoordinates([0.0, 1.0] + rects.flatMap { [clamp01($0.minY), clamp01($0.maxY)] })

        guard xs.count >= 2, ys.count >= 2 else {
            return (0.5, 0.5)
        }

        for xi in 0..<(xs.count - 1) {
            let x0 = xs[xi]
            let x1 = xs[xi + 1]
            guard x1 - x0 > epsilon else { continue }
            let midX = (x0 + x1) * 0.5

            for yi in 0..<(ys.count - 1) {
                let y0 = ys[yi]
                let y1 = ys[yi + 1]
                guard y1 - y0 > epsilon else { continue }
                let midY = (y0 + y1) * 0.5

                let covered = rects.contains { r in
                    midX >= r.minX - epsilon &&
                    midX <= r.maxX + epsilon &&
                    midY >= r.minY - epsilon &&
                    midY <= r.maxY + epsilon
                }
                if !covered {
                    return (midX, midY)
                }
            }
        }
        return nil
    }

    private static func clamp01(_ value: Double) -> Double {
        min(1.0, max(0.0, value))
    }

    private static func deduplicatedSortedCoordinates(_ values: [Double]) -> [Double] {
        let sorted = values.sorted()
        var result: [Double] = []
        for value in sorted {
            if let last = result.last, abs(last - value) <= epsilon {
                continue
            }
            result.append(value)
        }
        return result
    }
}
