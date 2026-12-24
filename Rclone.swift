// Cloud Drives runs rclone (rclone.org, MIT licence) for the actual work: signing in to each
// provider, and serving each drive to macOS over a local NFS connection. macOS mounts that
// with its own NFS client, so no kernel extension (macFUSE) is needed.
//
// rclone isn't shipped inside the plug-in (it would triple its size); it's downloaded from
// rclone.org the first time it's needed and kept in Application Support.

import Foundation

enum CloudPaths {
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MacMod's/Cloud Drives", isDirectory: true)
    }()
    static let rclone = support.appendingPathComponent("rclone")
    /// rclone's own config: one remote per drive. Passwords in it are obscured by rclone, and
    /// the file is only readable by the user.
    static let config = support.appendingPathComponent("rclone.conf")
    static let logs = support.appendingPathComponent("Logs", isDirectory: true)
    /// Local copies of open and recently used files, and changes waiting to upload.
    static let cache: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("com.tcord360.macmods.cloud", isDirectory: true)
    }()
    /// Where drives appear: ~/Cloud Drives/<name>.
    static let mountRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Cloud Drives", isDirectory: true)

    static func ensure() {
        let fm = FileManager.default
        for dir in [support, logs, cache, mountRoot] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: config.path) {
            fm.createFile(atPath: config.path, contents: Data(), attributes: [.posixPermissions: 0o600])
        }
    }
}

enum RcloneError: LocalizedError {
    case notInstalled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled: return "rclone isn't installed yet."
        case .failed(let message): return message
        }
    }
}

enum Rclone {
    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: CloudPaths.rclone.path) }

    /// "v1.76.1", or nil when rclone isn't there.
    static func installedVersion() async -> String? {
        guard isInstalled, let out = try? await run(["version"]) else { return nil }
        return out.split(separator: "\n").first.map { $0.replacingOccurrences(of: "rclone ", with: "") }
    }

    /// The newest stable version on rclone.org ("v1.76.1").
    static func latestVersion() async -> String? {
        guard let url = URL(string: "https://downloads.rclone.org/version.txt"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "rclone ", with: "")
    }

    /// Downloads the current rclone for this Mac's processor and puts it in Application Support.
    static func install() async throws {
        CloudPaths.ensure()
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "amd64"
        #endif
        guard let url = URL(string: "https://downloads.rclone.org/rclone-current-osx-\(arch).zip") else { return }
        let (zip, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw RcloneError.failed("Couldn't download rclone from rclone.org.")
        }
        let fm = FileManager.default
        let unpack = fm.temporaryDirectory.appendingPathComponent("rclone-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: unpack); try? fm.removeItem(at: zip) }
        _ = try await runTool("/usr/bin/ditto", ["-x", "-k", zip.path, unpack.path])
        let found = fm.enumerator(at: unpack, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .first { $0.lastPathComponent == "rclone" }
        guard let binary = found else { throw RcloneError.failed("The rclone download didn't contain rclone.") }
        let staged = CloudPaths.support.appendingPathComponent("rclone.new")
        try? fm.removeItem(at: staged)
        try fm.moveItem(at: binary, to: staged)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        _ = try? await runTool("/usr/bin/xattr", ["-d", "com.apple.quarantine", staged.path])
        if fm.fileExists(atPath: CloudPaths.rclone.path) {
            _ = try fm.replaceItemAt(CloudPaths.rclone, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: CloudPaths.rclone)
        }
    }

    /// Runs rclone with our config file and returns what it printed.
    @discardableResult
    static func run(_ args: [String]) async throws -> String {
        guard isInstalled else { throw RcloneError.notInstalled }
        return try await runTool(CloudPaths.rclone.path, args + ["--config", CloudPaths.config.path])
    }

    static func runTool(_ path: String, _ args: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            let collector = OutputCollector()
            pipe.fileHandleForReading.readabilityHandler = { h in collector.append(h.availableData) }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                collector.append(pipe.fileHandleForReading.readDataToEndOfFile())
                let text = collector.text
                if proc.terminationStatus == 0 {
                    cont.resume(returning: text)
                } else {
                    cont.resume(throwing: RcloneError.failed(Rclone.cleanError(text)))
                }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }

    /// The last meaningful line of rclone's output, without the timestamp and log level.
    static func cleanError(_ text: String) -> String {
        let lines = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        // The number is rclone's own Google project.
        if text.contains("202264815644") && text.contains("Quota exceeded") {
            return "Google's limit for the sign-in that rclone shares with everyone is used up. Sign in with your own client ID."
        }
        if text.contains("invalid_grant") {
            return "The sign-in has expired. Choose “Sign In Again…” in the drive's ⋯ menu."
        }
        let pick = lines.last { $0.contains("ERROR") || $0.contains("CRITICAL") || $0.contains("Failed") } ?? lines.last ?? "rclone failed."
        if let range = pick.range(of: #"^\d{4}/\d\d/\d\d \d\d:\d\d:\d\d (ERROR|CRITICAL|NOTICE|INFO) ?: ?"#,
                                  options: .regularExpression) {
            return String(pick[range.upperBound...])
        }
        return pick
    }

    /// Whether something on this Mac accepts connections on a port.
    static func isListening(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }

    /// A TCP port nothing is listening on, for a mount's remote-control API.
    static func freePort() -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return Int.random(in: 49152...65000) }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, len) == 0 && getsockname(fd, $0, &len) == 0
            }
        }
        guard bound else { return Int.random(in: 49152...65000) }
        return Int(UInt16(bigEndian: addr.sin_port))
    }
}

/// Thread-safe buffer for a process's output.
final class OutputCollector: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ more: Data) { lock.lock(); data.append(more); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}
