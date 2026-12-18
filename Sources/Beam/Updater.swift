import AppKit
import SwiftUI

/// Checks GitHub Releases for a newer version and installs it in place.
/// Releases must be tagged `vX.Y.Z` and carry a `Beam-X.Y.Z.zip` asset (scripts/release.sh does this).
final class Updater: ObservableObject {
    static let shared = Updater()
    static let repo = "sevansup/beam"

    struct Release: Equatable {
        let version: String
        let notes: String
        let pageURL: URL
        let zipURL: URL?
        let published: Date?
    }

    enum Status: Equatable {
        case idle, checking, upToDate, available(Release), downloading, installing, failed(String)
    }

    @Published var status: Status = .idle
    @Published private(set) var lastChecked: Date? = UserDefaults.standard.object(forKey: "beam.lastUpdateCheck") as? Date

    var onUpdateFound: ((Release) -> Void)?
    private var timer: Timer?

    // MARK: Checking

    /// Background checks: at launch and every 12h while running, if enabled.
    func startAutomaticChecks() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 12 * 3600, repeats: true) { [weak self] _ in
            self?.check(userInitiated: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.check(userInitiated: false) }
    }

    func check(userInitiated: Bool) {
        if !userInitiated && !AppState.shared.autoCheckUpdates { return }
        if status == .checking || status == .downloading || status == .installing { return }
        status = .checking
        fetchLatest { [weak self] result in
            guard let self else { return }
            self.lastChecked = Date()
            UserDefaults.standard.set(self.lastChecked, forKey: "beam.lastUpdateCheck")
            switch result {
            case .failure(let e):
                self.status = userInitiated ? .failed(e.localizedDescription) : .idle
            case .success(let r):
                if Self.isNewer(r.version, than: AppState.version) {
                    self.status = .available(r)
                    let skipped = UserDefaults.standard.string(forKey: "beam.skippedVersion")
                    if userInitiated || skipped != r.version { self.onUpdateFound?(r) }
                } else {
                    self.status = .upToDate
                }
            }
        }
    }

    func skip(_ r: Release) {
        UserDefaults.standard.set(r.version, forKey: "beam.skippedVersion")
    }

    func fetchLatest(_ done: @escaping (Result<Release, Error>) -> Void) {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Beam-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let result: Result<Release, Error> = Result {
                if let err { throw err }
                guard let http = resp as? HTTPURLResponse, let data else { throw UpdateError.message("No response") }
                if http.statusCode == 404 { throw UpdateError.message("No releases published yet") }
                guard http.statusCode == 200 else { throw UpdateError.message("GitHub returned \(http.statusCode)") }
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String,
                      let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else {
                    throw UpdateError.message("Unexpected response from GitHub")
                }
                let assets = json["assets"] as? [[String: Any]] ?? []
                let zip = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".zip") == true }
                    .flatMap { $0["browser_download_url"] as? String }
                    .flatMap(URL.init(string:))
                let date = (json["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
                return Release(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                               notes: (json["body"] as? String) ?? "", pageURL: page, zipURL: zip, published: date)
            }
            DispatchQueue.main.async { done(result) }
        }.resume()
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Installing

    enum UpdateError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    func install(_ r: Release, into dest: String = Bundle.main.bundlePath, relaunch: Bool = true) {
        guard let zipURL = r.zipURL else { NSWorkspace.shared.open(r.pageURL); return }
        let parent = (dest as NSString).deletingLastPathComponent
        guard FileManager.default.isWritableFile(atPath: parent) else {
            status = .failed("Can't write to \(parent). Download it from GitHub instead.")
            NSWorkspace.shared.open(r.pageURL)
            return
        }
        status = .downloading
        URLSession.shared.downloadTask(with: zipURL) { [weak self] tmp, _, err in
            guard let self else { return }
            let result: Result<String, Error> = Result {
                if let err { throw err }
                guard let tmp else { throw UpdateError.message("Download failed") }
                return try self.stage(zip: tmp)
            }
            DispatchQueue.main.async {
                switch result {
                case .failure(let e): self.status = .failed(e.localizedDescription)
                case .success(let newApp):
                    self.status = .installing
                    self.swap(newApp: newApp, dest: dest, relaunch: relaunch)
                }
            }
        }.resume()
    }

    /// Unzips the download and sanity-checks that it really is Beam.
    private func stage(zip: URL) throws -> String {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("beam-update-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let z = dir.appendingPathComponent("update.zip")
        try fm.moveItem(at: zip, to: z)
        try run("/usr/bin/ditto", ["-x", "-k", z.path, dir.path])
        guard let name = try fm.contentsOfDirectory(atPath: dir.path).first(where: { $0.hasSuffix(".app") }) else {
            throw UpdateError.message("Update didn't contain an app")
        }
        let app = dir.appendingPathComponent(name).path
        guard Bundle(path: app)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
            throw UpdateError.message("Downloaded app isn't Beam")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", app])
        return app
    }

    /// Hands off to a tiny shell script that waits for Beam to quit, swaps the bundle, and relaunches.
    private func swap(newApp: String, dest: String, relaunch: Bool) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        var script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf \(q(dest)) && /usr/bin/ditto \(q(newApp)) \(q(dest)) && /usr/bin/xattr -dr com.apple.quarantine \(q(dest))
        """
        if relaunch { script += "\n/usr/bin/open \(q(dest))" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "nohup /bin/bash -c \(q(script)) >/dev/null 2>&1 &"]
        do {
            try p.run()
            p.waitUntilExit()
            NSApp.terminate(nil)
            // Belt and braces: the swap script waits for this process to exit.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    @discardableResult
    private func run(_ tool: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw UpdateError.message("\((tool as NSString).lastPathComponent) failed (\(p.terminationStatus))")
        }
        return p.terminationStatus
    }
}

// MARK: - Update prompt

struct UpdatePromptView: View {
    @ObservedObject var updater = Updater.shared
    let release: Updater.Release
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Beam \(release.version) is available")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                    Text("You have \(AppState.version)\(release.published.map { " · released " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "")")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("WHAT'S NEW")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(Self.markdown(release.notes.isEmpty ? "No release notes." : release.notes))
                        .font(.system(size: 12.5))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 170)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            }

            if case .failed(let msg) = updater.status {
                Label(msg, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange)
            }

            HStack {
                Button("Skip This Version") { updater.skip(release); close() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Later") { close() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    updater.install(release)
                } label: {
                    HStack(spacing: 6) {
                        if updater.status == .downloading || updater.status == .installing {
                            ProgressView().controlSize(.small)
                        }
                        Text(updater.status == .downloading ? "Downloading…" : "Install & Relaunch")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(updater.status == .downloading || updater.status == .installing)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 440)
    }

    static func markdown(_ s: String) -> AttributedString {
        // Turn "- item" lines into bullets; keep inline **bold**/links via the Markdown parser.
        let text = s.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("- ") || t.hasPrefix("* ") { return "•  " + t.dropFirst(2) }
            if t.hasPrefix("#") { return "**" + t.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) + "**" }
            return String(line)
        }.joined(separator: "\n")
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}
