import Foundation

/// Public name, config directory (`~/.config/coffer`), bundle id, and `coffer://` scheme.
enum ProductIdentity {
    static let displayName = "Coffer"
    static let configDirectoryName = "coffer"
    static let menuBarImageName = "MenuBarIcon"
    static let githubRepoSlug = "machugram/coffer"
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/machugram/coffer/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/machugram/coffer/releases/latest")!
}

struct AvailableReleaseUpdate: Equatable, Sendable {
    let version: String
    let displayTag: String
    let releaseURL: URL
    let downloadURL: URL?
    /// The published sha256 of the disk image, when the release carries one.
    var checksumURL: URL? = nil
}

enum ReleaseUpdateChecker {
    static let lastCheckDefaultsKey = "coffer.releaseUpdate.lastCheckTimestamp"
    static let dismissedVersionDefaultsKey = "coffer.releaseUpdate.dismissedVersion"
    static let checkIntervalSeconds: TimeInterval = 24 * 60 * 60

    static func currentAppVersion(bundle: Bundle = .main) -> String {
        let raw = bundle.infoDictionary?["CFBundleShortVersionString"] as? String
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "0.0.0" : trimmed
    }

    static func shouldPerformAutomaticCheck(lastCheck: Date?, now: Date = Date()) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= checkIntervalSeconds
    }

    static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        guard let cand = parseVersion(candidate), let curr = parseVersion(current) else {
            return false
        }
        let maxCount = max(cand.core.count, curr.core.count)
        for index in 0..<maxCount {
            let lhs = index < cand.core.count ? cand.core[index] : 0
            let rhs = index < curr.core.count ? curr.core[index] : 0
            if lhs != rhs {
                return lhs > rhs
            }
        }
        // Equal numeric core: final release is newer than a prerelease.
        if !cand.isPrerelease && curr.isPrerelease {
            return true
        }
        return false
    }

    static func parseLatestRelease(from data: Data, currentVersion: String) throws -> AvailableReleaseUpdate? {
        let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        if payload.draft == true || payload.prerelease == true {
            return nil
        }
        guard isNewerVersion(payload.tagName, than: currentVersion) else {
            return nil
        }

        let normalizedVersion = stripLeadingVersionPrefix(payload.tagName)
        let displayTag = "v\(normalizedVersion)"

        let parsedHTMLURL = payload.htmlURL.flatMap(URL.init(string:))
        let releaseURL: URL
        if let parsedHTMLURL, parsedHTMLURL.scheme?.lowercased() == "https" {
            releaseURL = parsedHTMLURL
        } else {
            releaseURL = ProductIdentity.releasesPageURL
        }

        let downloadURL: URL? = payload.assets?
            .first(where: { $0.name.lowercased().hasSuffix(".dmg") })
            .flatMap { URL(string: $0.browserDownloadURL) }
            .flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }

        let checksumURL: URL? = payload.assets?
            .first(where: { $0.name.lowercased().hasSuffix(".dmg.sha256") })
            .flatMap { URL(string: $0.browserDownloadURL) }
            .flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }

        return AvailableReleaseUpdate(
            version: normalizedVersion,
            displayTag: displayTag,
            releaseURL: releaseURL,
            downloadURL: downloadURL,
            checksumURL: checksumURL
        )
    }

    static func fetchLatestRelease(
        currentVersion: String = currentAppVersion(),
        session: URLSession = .shared
    ) async throws -> AvailableReleaseUpdate? {
        var request = URLRequest(url: ProductIdentity.latestReleaseAPIURL, timeoutInterval: 8)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Coffer/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if http.statusCode == 404 {
            return nil
        }
        guard (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try parseLatestRelease(from: data, currentVersion: currentVersion)
    }

    private struct GitHubReleasePayload: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: String

            private enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }

        let tagName: String
        let htmlURL: String?
        let draft: Bool?
        let prerelease: Bool?
        let assets: [Asset]?

        private enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
            case draft
            case prerelease
            case assets
        }
    }

    private struct ParsedVersion {
        let core: [Int]
        let isPrerelease: Bool
    }

    private static func stripLeadingVersionPrefix(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.first == "v" || trimmed.first == "V" {
            trimmed.removeFirst()
        }
        return trimmed
    }

    private static func parseVersion(_ raw: String) -> ParsedVersion? {
        var s = stripLeadingVersionPrefix(raw)
        if let plusIndex = s.firstIndex(of: "+") {
            s = String(s[..<plusIndex])
        }
        guard !s.isEmpty else { return nil }

        let coreString: String
        let isPrerelease: Bool
        if let dashIndex = s.firstIndex(of: "-") {
            coreString = String(s[..<dashIndex])
            let suffix = String(s[s.index(after: dashIndex)...])
            isPrerelease = !suffix.isEmpty
        } else {
            coreString = s
            isPrerelease = false
        }

        let parts = coreString.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty,
                  part.allSatisfy(\.isASCII),
                  part.allSatisfy(\.isNumber),
                  let value = Int(part),
                  value >= 0
            else {
                return nil
            }
            nums.append(value)
        }
        return ParsedVersion(core: nums, isPrerelease: isPrerelease)
    }
}
