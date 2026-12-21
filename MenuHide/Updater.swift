import AppKit
import Combine
import CryptoKit

/// Updates the app from its GitHub releases: finds the newest release, downloads the DMG,
/// checks it against the SHA-256 in the release notes, swaps the app and relaunches.
/// The same file is used by EasyNotch and MenuHide (keep both copies equal).
final class Updater: ObservableObject {
    struct Release: Equatable {
        let version: String
        let notes: String
        let dmg: URL
        let sha256: String?
        let page: URL
    }

    enum Phase: Equatable {
        case idle, checking, upToDate, available, downloading, installing
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var release: Release?
    @Published private(set) var lastCheck: Date?

    let repository: String
    /// Builds made on this Mac (personal integrations, own signature) shouldn't be replaced by a release.
    let canInstall: Bool
    var onAvailable: ((Release) -> Void)?

    private var timer: Timer?

    init(repository: String, canInstall: Bool = true) {
        self.repository = repository
        self.canInstall = canInstall
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Checks now and then once a day.
    func startAutomaticChecks() {
        guard timer == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.check(silently: true) }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            self?.check(silently: true)
        }
    }

    func stopAutomaticChecks() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Check

    func check(silently: Bool = false) {
        guard phase != .checking, phase != .downloading, phase != .installing else { return }
        phase = .checking
        Task { [weak self] in
            guard let self else { return }
            do {
                let found = try await self.fetchLatest()
                await MainActor.run {
                    self.lastCheck = Date()
                    if let found, Self.isNewer(found.version, than: Self.currentVersion) {
                        let isNew = self.release != found
                        self.release = found
                        self.phase = .available
                        if isNew { self.onAvailable?(found) }
                    } else {
                        self.release = nil
                        self.phase = .upToDate
                    }
                }
            } catch {
                await MainActor.run { self.phase = silently ? .idle : .failed(error.localizedDescription) }
            }
        }
    }

    private func fetchLatest() async throws -> Release? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 404 { return nil }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else { throw UpdateError.message("Unexpected answer from GitHub.") }
        let body = json["body"] as? String ?? ""
        let assets = json["assets"] as? [[String: Any]] ?? []
        guard let asset = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".dmg") == true }),
              let link = asset["browser_download_url"] as? String, let dmg = URL(string: link) else { return nil }
        let page = URL(string: json["html_url"] as? String ?? "") ?? URL(string: "https://github.com/\(repository)/releases")!
        return Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                       notes: Self.cleanNotes(body), dmg: dmg, sha256: Self.sha256(in: body), page: page)
    }

    /// "SHA-256 (DMG): `abc…`" as written by the release workflow.
    static func sha256(in notes: String) -> String? {
        guard let range = notes.range(of: #"SHA-256 \(DMG\): `([0-9a-fA-F]{64})`"#, options: .regularExpression) else { return nil }
        let match = String(notes[range])
        return match.split(separator: "`").dropFirst().first.map { $0.lowercased() }
    }

    private static func cleanNotes(_ body: String) -> String {
        body.components(separatedBy: "SHA-256 (DMG)").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? body
    }

    /// Compares dotted versions numerically: 0.10 > 0.9, 1.0 == 1.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Install

    func install() {
        guard canInstall, let release, phase == .available || phase.isFailure else { return }
        phase = .downloading
        Task { [weak self] in
            guard let self else { return }
            do {
                let app = try await self.download(release)
                await MainActor.run { self.phase = .installing }
                try self.replaceAndRelaunch(with: app)
            } catch {
                await MainActor.run { self.phase = .failed(error.localizedDescription) }
            }
        }
    }

    private func download(_ release: Release) async throws -> URL {
        let (file, _) = try await URLSession.shared.download(from: release.dmg)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let dmg = work.appendingPathComponent("update.dmg")
        try FileManager.default.moveItem(at: file, to: dmg)

        guard let expected = release.sha256 else { throw UpdateError.message("The release has no checksum.") }
        let digest = SHA256.hash(data: try Data(contentsOf: dmg, options: .mappedIfSafe))
        let actual = digest.map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { throw UpdateError.message("The download is damaged (checksum mismatch).") }

        let mount = work.appendingPathComponent("mount")
        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        let name = Bundle.main.bundleURL.lastPathComponent
        let source = mount.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw UpdateError.message("\(name) is missing in the download.")
        }
        let copy = work.appendingPathComponent(name)
        try run("/usr/bin/ditto", [source.path, copy.path])
        guard Bundle(url: copy)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw UpdateError.message("The download contains a different app.")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", copy.path])
        return copy
    }

    /// A small shell script waits until this process ends, swaps the bundle and opens the new one.
    private func replaceAndRelaunch(with app: URL) throws {
        let target = Bundle.main.bundleURL
        let script = """
        while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done
        rm -rf "$2" && /usr/bin/ditto "$1" "$2" && /usr/bin/xattr -dr com.apple.quarantine "$2"
        /usr/bin/open "$2"
        rm -rf "$(dirname "$1")"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script, "updater", app.path, target.path]
        try process.run()
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.message("\((tool as NSString).lastPathComponent) failed: \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return output
    }
}

extension Updater.Phase {
    var isFailure: Bool { if case .failed = self { return true } else { return false } }
}

enum UpdateError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}
