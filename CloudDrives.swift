// Cloud Drives: Dropbox, Google Drive, OneDrive, Box, pCloud and network storage (SMB, SFTP,
// WebDAV, FTP) as drives in Finder, under ~/Cloud Drives.
//
// Apps open and save files there directly: open a .blend file in Blender, hit save, done.
// Each drive is an `rclone nfsmount` with a full local cache: files are read into the cache
// when opened, saves land in the cache at disk speed, and rclone uploads the changes a few
// seconds after the file is closed. Changes that haven't uploaded yet survive a quit or a
// restart and are uploaded the next time the drive connects.

import Foundation
import AppKit

// MARK: - Providers

struct ProviderField: Identifiable {
    let key: String          // rclone option name
    let label: String
    var placeholder = ""
    var isPassword = false
    var optional = false
    var choices: [(value: String, label: String)] = []
    var id: String { key }
}

enum CloudProvider: String, Codable, CaseIterable, Identifiable {
    case dropbox, googleDrive, oneDrive, box, pcloud, smb, sftp, webdav, ftp

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dropbox: return "Dropbox"
        case .googleDrive: return "Google Drive"
        case .oneDrive: return "OneDrive"
        case .box: return "Box"
        case .pcloud: return "pCloud"
        case .smb: return "Network share (SMB)"
        case .sftp: return "SFTP / SSH server"
        case .webdav: return "WebDAV (Nextcloud, ownCloud…)"
        case .ftp: return "FTP server"
        }
    }

    var rcloneType: String {
        switch self {
        case .dropbox: return "dropbox"
        case .googleDrive: return "drive"
        case .oneDrive: return "onedrive"
        case .box: return "box"
        case .pcloud: return "pcloud"
        case .smb: return "smb"
        case .sftp: return "sftp"
        case .webdav: return "webdav"
        case .ftp: return "ftp"
        }
    }

    var symbol: String {
        switch self {
        case .dropbox, .googleDrive, .oneDrive, .box, .pcloud: return "cloud"
        case .smb: return "server.rack"
        case .sftp: return "terminal"
        case .webdav, .ftp: return "network"
        }
    }

    /// Signs in through the browser instead of a password.
    var usesBrowserSignIn: Bool {
        switch self {
        case .dropbox, .googleDrive, .oneDrive, .box, .pcloud: return true
        default: return false
        }
    }

    var fields: [ProviderField] {
        switch self {
        case .smb:
            return [ProviderField(key: "host", label: "Server", placeholder: "nas.local or 192.168.1.10"),
                    ProviderField(key: "user", label: "User name", optional: true),
                    ProviderField(key: "pass", label: "Password", isPassword: true, optional: true),
                    ProviderField(key: "domain", label: "Domain", placeholder: "WORKGROUP", optional: true)]
        case .sftp:
            return [ProviderField(key: "host", label: "Server", placeholder: "server.example.com"),
                    ProviderField(key: "port", label: "Port", placeholder: "22", optional: true),
                    ProviderField(key: "user", label: "User name"),
                    ProviderField(key: "pass", label: "Password", placeholder: "Empty to use your SSH keys",
                                  isPassword: true, optional: true)]
        case .webdav:
            return [ProviderField(key: "url", label: "Address", placeholder: "https://cloud.example.com/remote.php/dav/files/me"),
                    ProviderField(key: "vendor", label: "Server type",
                                  choices: [("nextcloud", "Nextcloud"), ("owncloud", "ownCloud"),
                                            ("sharepoint", "SharePoint"), ("other", "Other")]),
                    ProviderField(key: "user", label: "User name", optional: true),
                    ProviderField(key: "pass", label: "Password", isPassword: true, optional: true)]
        case .ftp:
            return [ProviderField(key: "host", label: "Server", placeholder: "ftp.example.com"),
                    ProviderField(key: "port", label: "Port", placeholder: "21", optional: true),
                    ProviderField(key: "user", label: "User name", optional: true),
                    ProviderField(key: "pass", label: "Password", isPassword: true, optional: true),
                    ProviderField(key: "explicit_tls", label: "Encryption",
                                  choices: [("false", "None"), ("true", "Explicit TLS")])]
        default:
            return []
        }
    }

    /// The user's own OAuth app, for when the one rclone shares with everyone is blocked or
    /// rate-limited (Google often answers "Access blocked: rate_limit_exceeded").
    var ownAppFields: [ProviderField] {
        guard usesBrowserSignIn else { return [] }
        return [ProviderField(key: "client_id", label: "Client ID", placeholder: "….apps.googleusercontent.com"),
                ProviderField(key: "client_secret", label: "Client secret", isPassword: true)]
    }

    /// rclone's shared Google sign-in is being retired and is over its limit most of the time, so
    /// Google Drive only works with the user's own.
    var needsOwnApp: Bool { self == .googleDrive }

    /// Step-by-step instructions for making your own client ID.
    var ownAppHelp: URL? {
        guard usesBrowserSignIn else { return nil }
        let anchor = self == .googleDrive ? "google-drive-use-your-own-client-id" : "use-your-own-client-id"
        return URL(string: "https://github.com/Tcord360/MacCloud#\(anchor)")
    }

    /// What the folder field means for this provider.
    var folderLabel: String { self == .smb ? "Share" : "Folder" }
    var folderPlaceholder: String {
        self == .smb ? "Share name, e.g. Media or Media/Projects" : "Optional: only show this folder"
    }
    var folderRequired: Bool { self == .smb }
}

// MARK: - Google's own app

/// Google Drive for desktop. It signs in without a client ID and puts each account in Finder by
/// itself, so Cloud Drives only helps to set it up and shows its accounts.
enum GoogleApp {
    struct Account: Identifiable, Equatable {
        let email: String
        let folder: URL
        var id: String { email }
    }

    private static let bundleID = "com.google.drivefs"
    private static let download = URL(string: "https://dl.google.com/drive-file-stream/GoogleDrive.dmg")!

    static var isInstalled: Bool { appURL != nil }
    private static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    static func openOrDownload() {
        if let appURL {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(download)
        }
    }

    /// The signed-in accounts: macOS keeps each one in ~/Library/CloudStorage/GoogleDrive-<email>.
    static func accounts() -> [Account] {
        guard isInstalled else { return [] }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        let prefix = "GoogleDrive-"
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { $0.hasPrefix(prefix) }
            .sorted()
            .map { Account(email: String($0.dropFirst(prefix.count)), folder: root.appendingPathComponent($0, isDirectory: true)) }
    }
}

// MARK: - Drives

struct CloudDrive: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var provider: CloudProvider
    /// Name of this drive's remote in rclone.conf.
    var remote: String
    /// Folder inside the remote to show (the share for SMB). Empty for everything.
    var folder: String = ""
    /// Keep it connected: reconnect at start, after waking and when the network returns.
    var keepConnected = true

    var mountPoint: URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return CloudPaths.mountRoot.appendingPathComponent(safe, isDirectory: true)
    }

    var remotePath: String { "\(remote):\(folder)" }

    /// The name of the computer Finder shows this drive under. A colon, comma, slash or bracket
    /// means something else to the mount command.
    var deviceName: String {
        let clean = name.map { ":,/[]".contains($0) ? "-" : $0 }
        return clean.isEmpty ? "Cloud Drive" : String(clean)
    }
}

enum CloudPrefs {
    static let store = UserDefaults(suiteName: "com.tcord360.macmods.cloud") ?? .standard

    static var drives: [CloudDrive] {
        get {
            guard let data = store.data(forKey: "drives"),
                  let drives = try? JSONDecoder().decode([CloudDrive].self, from: data) else { return [] }
            return drives
        }
        set { store.set(try? JSONEncoder().encode(newValue), forKey: "drives") }
    }

    /// Most local disk space the cache may use, in GB.
    static var cacheGB: Int {
        get { store.object(forKey: "cacheGB") as? Int ?? 20 }
        set { store.set(newValue, forKey: "cacheGB") }
    }
}

enum MountState: Equatable {
    case disconnected
    case connecting
    case connected
    case failed(String)

    var label: String {
        switch self {
        case .disconnected: return "Not connected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .failed(let why): return "Failed: \(why)"
        }
    }
}

struct DriveActivity: Equatable {
    var uploading = 0
    var errored = 0
}

// MARK: - Manager

@MainActor
final class CloudDriveManager: ObservableObject {
    @Published private(set) var drives: [CloudDrive] = CloudPrefs.drives
    @Published private(set) var states: [UUID: MountState] = [:]
    @Published private(set) var activity: [UUID: DriveActivity] = [:]
    @Published private(set) var rcloneVersion: String?
    @Published private(set) var rcloneUpdate: String?
    @Published private(set) var installing = false
    @Published var installError: String?
    @Published var cacheGB: Int = CloudPrefs.cacheGB {
        didSet { CloudPrefs.cacheGB = cacheGB }
    }

    /// A browser sign-in that's waiting for the user.
    @Published private(set) var signingIn = false
    @Published private(set) var signInURL: URL?

    private var mounts: [UUID: MountProcess] = [:]
    /// Drives on their way out, by mount point. Nothing new is mounted there until they are gone:
    /// the old rclone would otherwise unmount the new drive.
    private var releasing: [String: MountProcess] = [:]
    private var signInProcess: Process?
    private var timer: Timer?
    private var retryAt: [UUID: Date] = [:]
    private var retryCount: [UUID: Int] = [:]
    private var observers: [NSObjectProtocol] = []
    private var running = false

    init() {
        for d in drives { states[d.id] = .disconnected }
    }

    // MARK: Lifecycle

    func start() {
        guard !running else { return }
        running = true
        CloudPaths.ensure()
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self?.retryAt.removeAll()
                self?.reconnectWanted()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.disconnectAll(wait: true) }
        })
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        Task {
            await refreshRcloneVersion()
            if Rclone.isInstalled { reconnectWanted() }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        timer?.invalidate()
        timer = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        cancelSignIn()
        disconnectAll(wait: true)
    }

    // MARK: rclone

    func refreshRcloneVersion() async {
        rcloneVersion = await Rclone.installedVersion()
        if let installed = rcloneVersion, let latest = await Rclone.latestVersion(),
           latest != installed, !installed.contains("DEV") {
            rcloneUpdate = latest
        } else {
            rcloneUpdate = nil
        }
    }

    func installRclone() {
        guard !installing else { return }
        installing = true
        installError = nil
        Task {
            do {
                try await Rclone.install()
            } catch {
                installError = error.localizedDescription
            }
            installing = false
            await refreshRcloneVersion()
            if Rclone.isInstalled { reconnectWanted() }
        }
    }

    // MARK: Adding and removing drives

    /// Creates the drive's rclone remote. Browser providers open the sign-in page and wait for it.
    func addDrive(name: String, provider: CloudProvider, values: [String: String], folder: String) async throws {
        let cleanName = name.trimmingCharacters(in: .whitespaces)
        guard !cleanName.isEmpty else { throw RcloneError.failed("Give the drive a name.") }
        guard !drives.contains(where: { $0.name.caseInsensitiveCompare(cleanName) == .orderedSame }) else {
            throw RcloneError.failed("There's already a drive called \(cleanName).")
        }
        if !Rclone.isInstalled { try await Rclone.install(); await refreshRcloneVersion() }
        CloudPaths.ensure()

        let remote = "macmods_" + UUID().uuidString.prefix(8).lowercased()
        var args = ["config", "create", remote, provider.rcloneType] + Self.arguments(values)
        if provider.usesBrowserSignIn {
            try await runSignIn(args)
        } else {
            args.append("--obscure")
            try await Rclone.run(args)
        }

        let trimmedFolder = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        // Check that the settings work before keeping the drive.
        do {
            try await check("\(remote):\(trimmedFolder)")
        } catch {
            _ = try? await Rclone.run(["config", "delete", remote])
            throw error
        }

        let drive = CloudDrive(name: cleanName, provider: provider, remote: remote, folder: trimmedFolder)
        drives.append(drive)
        save()
        states[drive.id] = .disconnected
        connect(drive)
    }

    private func runSignIn(_ args: [String]) async throws {
        signingIn = true
        signInURL = nil
        defer { signingIn = false; signInURL = nil; signInProcess = nil }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = CloudPaths.rclone
            p.arguments = args + ["--config", CloudPaths.config.path]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.standardInput = FileHandle.nullDevice
            let collector = OutputCollector()
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                collector.append(h.availableData)
                // rclone prints the sign-in address in case the browser didn't open.
                let text = collector.text
                if let r = text.range(of: #"http://127\.0\.0\.1:53682/auth\?state=[A-Za-z0-9_\-]+"#, options: .regularExpression),
                   let url = URL(string: String(text[r])) {
                    Task { @MainActor in if self?.signInURL == nil { self?.signInURL = url } }
                }
            }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                collector.append(pipe.fileHandleForReading.readDataToEndOfFile())
                if proc.terminationStatus == 0 {
                    cont.resume()
                } else if proc.terminationReason == .uncaughtSignal {
                    cont.resume(throwing: RcloneError.failed("Sign-in cancelled."))
                } else {
                    cont.resume(throwing: RcloneError.failed(Rclone.cleanError(collector.text)))
                }
            }
            do {
                try p.run()
                signInProcess = p
            } catch {
                cont.resume(throwing: error)
            }
        }
    }

    /// Signs in to an existing drive again: the sign-in expired, or it should use another client
    /// ID. Everything else about the drive stays, including changes still waiting to upload.
    func signInAgain(_ drive: CloudDrive, values: [String: String]) async throws {
        // Sign in on a temporary remote, so cancelling leaves the drive as it was.
        let temporary = "macmods_" + UUID().uuidString.prefix(8).lowercased()
        do {
            try await runSignIn(["config", "create", temporary, drive.provider.rcloneType] + Self.arguments(values))
            try await check("\(temporary):\(drive.folder)")
            guard let settings = await Self.remotes()[temporary] else { throw RcloneError.failed("The sign-in wasn't saved.") }
            // The running rclone also saves its sign-in now and then, so stop it first.
            disconnect(drive)
            for _ in 0..<160 where releasing[drive.mountPoint.path] != nil {
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            let noOwnApp = ["client_id", "client_secret"].filter { (settings[$0] ?? "").isEmpty }.map { $0 + "=" }
            try await Rclone.run(["config", "update", drive.remote] + Self.arguments(settings.filter { $0.key != "type" })
                                 + noOwnApp + ["--non-interactive"])
        } catch {
            _ = try? await Rclone.run(["config", "delete", temporary])
            if drive.keepConnected { connect(drive) }
            throw error
        }
        _ = try? await Rclone.run(["config", "delete", temporary])
        retryCount[drive.id] = 0
        setKeepConnected(drive, true)
    }

    /// The client ID and secret of a drive, or of any drive of this kind, to fill in for the user.
    func ownApp(for provider: CloudProvider, drive: CloudDrive? = nil) async -> [String: String] {
        let all = await Self.remotes()
        let candidates = [drive].compactMap { $0 } + drives.filter { $0.provider == provider }
        for d in candidates {
            if let r = all[d.remote], let id = r["client_id"], !id.isEmpty, let secret = r["client_secret"], !secret.isEmpty {
                return ["client_id": id, "client_secret": secret]
            }
        }
        return [:]
    }

    /// Everything in rclone.conf, by remote.
    private static func remotes() async -> [String: [String: String]] {
        guard let text = try? await Rclone.run(["config", "dump"]), let start = text.firstIndex(of: "{"),
              let json = try? JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [String: [String: Any]]
        else { return [:] }
        return json.mapValues { $0.compactMapValues { $0 as? String } }
    }

    private static func arguments(_ values: [String: String]) -> [String] {
        values.sorted { $0.key < $1.key }.compactMap { key, value in
            let v = value.trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : "\(key)=\(v)"
        }
    }

    /// Lists the top folder once, to see whether the settings work.
    private func check(_ path: String) async throws {
        do {
            try await Rclone.run(["lsf", path, "--max-depth", "1", "--dirs-only",
                                  "--contimeout", "15s", "--timeout", "30s", "--low-level-retries", "3", "--retries", "1"])
        } catch {
            throw RcloneError.failed("Couldn't open the drive: \(error.localizedDescription)")
        }
    }

    func cancelSignIn() {
        signInProcess?.terminate()
    }

    func remove(_ drive: CloudDrive) {
        disconnect(drive)
        drives.removeAll { $0.id == drive.id }
        save()
        states[drive.id] = nil
        activity[drive.id] = nil
        Task {
            _ = try? await Rclone.run(["config", "delete", drive.remote])
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            // Only an empty folder is removed, never one with files in it.
            if !MountInfo.isMounted(drive.mountPoint.path) { _ = rmdir(drive.mountPoint.path) }
        }
    }

    func setKeepConnected(_ drive: CloudDrive, _ on: Bool) {
        guard let i = drives.firstIndex(where: { $0.id == drive.id }) else { return }
        drives[i].keepConnected = on
        save()
        on ? connect(drives[i]) : disconnect(drives[i])
    }

    private func save() { CloudPrefs.drives = drives }

    // MARK: Connecting

    func connect(_ drive: CloudDrive) {
        guard running, Rclone.isInstalled, mounts[drive.id] == nil else { return }
        let point = drive.mountPoint
        if releasing[point.path] != nil {
            states[drive.id] = .connecting   // release() connects it once the old one is gone
            return
        }
        let fm = FileManager.default

        let mount = MountProcess(drive: drive, cacheGB: cacheGB)
        mount.findLeftover(besides: Set(mounts.values.compactMap(\.pid) + releasing.values.compactMap(\.pid)))
        if !mount.isGone {
            // Left over from a crash or a quit that didn't get to unmount: clear that first.
            states[drive.id] = .connecting
            release(mount)
            return
        }
        try? fm.createDirectory(at: point, withIntermediateDirectories: true)
        if let items = try? fm.contentsOfDirectory(atPath: point.path), !items.filter({ $0 != ".DS_Store" }).isEmpty,
           !MountInfo.isMounted(point.path) {
            states[drive.id] = .failed("\(point.path) has files in it. Move them away so the drive can appear there.")
            return
        }
        try? fm.removeItem(at: point.appendingPathComponent(".DS_Store"))

        mounts[drive.id] = mount
        states[drive.id] = .connecting
        mount.onExit = { [weak self] message in
            Task { @MainActor in self?.mountEnded(drive.id, mount, message) }
        }
        do {
            try mount.start()
        } catch {
            mounts[drive.id] = nil
            states[drive.id] = .failed(error.localizedDescription)
            return
        }
        // Wait for macOS to show the drive.
        Task {
            var mountError: String?
            for _ in 0..<120 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard mounts[drive.id] === mount else { return }
                mountError = await mount.attach()
                guard mounts[drive.id] === mount else { return }
                if MountInfo.isMounted(point.path) {
                    states[drive.id] = .connected
                    retryCount[drive.id] = 0
                    return
                }
            }
            if mounts[drive.id] === mount, states[drive.id] == .connecting {
                lost(drive.id, mount, mount.lastError() ?? mountError ?? "The drive didn't appear in time")
            }
        }
    }

    func disconnect(_ drive: CloudDrive) {
        retryAt[drive.id] = nil
        guard let mount = mounts.removeValue(forKey: drive.id) else {
            states[drive.id] = .disconnected
            return
        }
        release(mount)
        states[drive.id] = .disconnected
        activity[drive.id] = nil
    }

    /// Stops a drive's rclone and waits until its mount is gone, then connects the drive that
    /// should be there now, if it was turned back on in the meantime.
    private func release(_ mount: MountProcess) {
        let path = mount.drive.mountPoint.path
        releasing[path] = mount
        mount.close { [weak self] in
            Task { @MainActor in self?.released(path, mount) }
        }
    }

    private func released(_ path: String, _ mount: MountProcess) {
        guard releasing[path] === mount else { return }
        releasing[path] = nil
        for d in drives where d.keepConnected && d.mountPoint.path == path && states[d.id] == .connecting && mounts[d.id] == nil {
            if MountInfo.isMounted(path) {
                states[d.id] = .failed("macOS can't let go of the previous connection. Restarting the Mac helps.")
                retryAt[d.id] = Date().addingTimeInterval(60)
            } else {
                connect(d)
            }
        }
    }

    func connectAll() {
        for d in drives where !d.keepConnected { setKeepConnected(d, true) }
        retryAt.removeAll()
        reconnectWanted()
    }

    func disconnectAll(wait: Bool = false) {
        let active = Array(mounts.values)
        let all = active + releasing.values
        mounts.removeAll()
        for d in drives { states[d.id] = .disconnected }
        activity.removeAll()
        active.forEach { release($0) }
        if wait {
            let deadline = Date().addingTimeInterval(5)
            while all.contains(where: { !$0.isGone }) && Date() < deadline { usleep(100_000) }
            all.forEach { $0.removeEmptyMountPoint() }
        }
    }

    private func reconnectWanted() {
        for d in drives where d.keepConnected && mounts[d.id] == nil { connect(d) }
    }

    private func mountEnded(_ id: UUID, _ mount: MountProcess, _ message: String?) {
        guard mounts[id] === mount else { return }   // stopped on purpose
        lost(id, mount, message ?? "rclone stopped")
    }

    /// A drive that should be connected no longer is.
    private func lost(_ id: UUID, _ mount: MountProcess, _ message: String) {
        mounts[id] = nil
        // Also unmounts: with nothing serving the mount, apps touching it would hang.
        release(mount)
        activity[id] = nil
        states[id] = .failed(message)
        // Try again later, waiting longer each time (network gone, server asleep…).
        let n = (retryCount[id] ?? 0) + 1
        retryCount[id] = n
        retryAt[id] = Date().addingTimeInterval(min(300, 10 * pow(2, Double(n - 1))))
    }

    private func tick() {
        let now = Date()
        for d in drives where d.keepConnected && mounts[d.id] == nil {
            if let at = retryAt[d.id], at <= now {
                retryAt[d.id] = nil
                connect(d)
            }
        }
        for (id, mount) in mounts where states[id] == .connected {
            // Ejected in Finder or dropped by macOS while rclone keeps running. Files saved there
            // now would stay on this Mac, so don't keep saying it's connected.
            guard MountInfo.isMounted(mount.drive.mountPoint.path) else {
                lost(id, mount, "The drive was ejected")
                continue
            }
            Task {
                if let stats = await mount.stats() { activity[id] = stats }
            }
        }
    }

    // MARK: Summary

    var connectedCount: Int { states.values.filter { $0 == .connected }.count }
    var uploadingCount: Int { activity.values.reduce(0) { $0 + $1.uploading } }
    var erroredCount: Int { activity.values.reduce(0) { $0 + $1.errored } }

    var statusText: String {
        if drives.isEmpty { return "No drives yet" }
        if !Rclone.isInstalled { return installing ? "Installing rclone…" : "Needs rclone" }
        if erroredCount > 0 { return "\(erroredCount) file\(erroredCount == 1 ? "" : "s") failed to upload" }
        if uploadingCount > 0 { return "Uploading \(uploadingCount) file\(uploadingCount == 1 ? "" : "s")…" }
        let failed = drives.filter { if case .failed = states[$0.id] { return $0.keepConnected } else { return false } }
        if !failed.isEmpty { return "\(failed.count) drive\(failed.count == 1 ? "" : "s") not connected" }
        return "\(connectedCount) of \(drives.count) connected"
    }

    var needsAttention: Bool {
        if !drives.isEmpty && !Rclone.isInstalled { return true }
        if erroredCount > 0 { return true }
        return drives.contains { d in
            if case .failed = states[d.id] { return d.keepConnected } else { return false }
        }
    }

    func open(_ drive: CloudDrive) {
        NSWorkspace.shared.open(drive.mountPoint)
    }

    func openLog(_ drive: CloudDrive) {
        let log = CloudPaths.logs.appendingPathComponent("\(drive.remote).log")
        if FileManager.default.fileExists(atPath: log.path) { NSWorkspace.shared.open(log) }
    }
}

// MARK: - One mount

/// One drive: an `rclone serve nfs` process and the mount that shows it in Finder. Mounting it here
/// rather than with `rclone nfsmount` lets the drive have a name of its own in Finder's sidebar.
final class MountProcess: @unchecked Sendable {
    let drive: CloudDrive
    let cacheGB: Int
    let rcPort = Rclone.freePort()
    let nfsPort = Rclone.freePort()
    var onExit: ((String?) -> Void)?
    private let process = Process()

    init(drive: CloudDrive, cacheGB: Int) {
        self.drive = drive
        self.cacheGB = cacheGB
    }

    /// rclone has stopped and nothing is mounted anymore.
    var isGone: Bool { pid == nil && !MountInfo.isMounted(drive.mountPoint.path) }
    /// The running rclone: ours, or one an earlier MacMod's left behind.
    var pid: pid_t? {
        if process.isRunning { return process.processIdentifier }
        if let leftover, Self.isRclone(leftover) { return leftover }
        return nil
    }
    private var leftover: pid_t?
    private var pidFile: URL { CloudPaths.support.appendingPathComponent("\(drive.remote).pid") }

    /// Looks for an rclone that's still serving this drive because MacMod's crashed. `besides` are
    /// the ones in use now: after a restart an old number can belong to another drive's rclone.
    func findLeftover(besides inUse: Set<pid_t>) {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8), let old = pid_t(text),
              !inUse.contains(old), Self.isRclone(old) else { return }
        leftover = old
    }

    private static func isRclone(_ pid: pid_t) -> Bool {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return String(cString: buffer) == CloudPaths.rclone.path
    }
    var logFile: URL { CloudPaths.logs.appendingPathComponent("\(drive.remote).log") }

    func start() throws {
        try? FileManager.default.removeItem(at: logFile)
        process.executableURL = CloudPaths.rclone
        process.arguments = [
            "serve", "nfs", drive.remotePath, "--addr", "127.0.0.1:\(nfsPort)",
            "--config", CloudPaths.config.path,
            // Files live in a local cache while in use: apps read and save at disk speed, and
            // saves that write a temporary file and rename it over the old one (Blender,
            // Office, Photoshop…) work. Changes upload 5 seconds after the file is closed.
            "--vfs-cache-mode", "full",
            "--vfs-cache-max-size", "\(cacheGB)G",
            "--vfs-cache-max-age", "168h",
            "--vfs-write-back", "5s",
            "--cache-dir", CloudPaths.cache.path,
            "--nfs-cache-type", "disk",
            "--dir-cache-time", "1m",
            "--rc", "--rc-addr", "127.0.0.1:\(rcPort)", "--rc-no-auth",
            "--log-file", logFile.path, "--log-level", "NOTICE",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.onExit?(self.lastError())
        }
        try process.run()
        try? "\(process.processIdentifier)".write(to: pidFile, atomically: true, encoding: .utf8)
    }

    /// Mounts the drive if rclone is ready for it. Returns what went wrong, if anything.
    func attach() async -> String? {
        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Thread.detachNewThread { done.resume(returning: self.mountNow()) }
        }
    }

    private func mountNow() -> String? {
        let point = drive.mountPoint.path
        guard process.isRunning, !MountInfo.isMounted(point), Rclone.isListening(nfsPort) else { return nil }
        var options = ["port=\(nfsPort)", "mountport=\(nfsPort)", "tcp",
                       // Locks over the local connection aren't supported; macOS keeps them itself.
                       "locallocks",
                       // rclone answers one request at a time, so opening a big file holds up the rest.
                       // By default macOS then says "Server connections interrupted" within 10
                       // seconds. With a fixed 60-second timer it takes minutes of silence.
                       // MacMod's itself notices when rclone stops or an upload fails.
                       "dumbtimer", "timeo=600"]
        // With "localhost", mount_nfs connects to this Mac whatever name the server is given, and
        // Finder shows that name. Older versions of macOS don't know the option.
        options.append("localhost")
        var result = Self.run("/sbin/mount", ["-t", "nfs", "-o", options.joined(separator: ","), "\(drive.deviceName):/", point], limit: 20)
        if !MountInfo.isMounted(point), process.isRunning {
            options.removeLast()
            result = Self.run("/sbin/mount", ["-t", "nfs", "-o", options.joined(separator: ","), "localhost:/", point], limit: 20)
        }
        guard MountInfo.isMounted(point) else { return result }
        return nil
    }

    /// Unmounts the drive and stops rclone on a thread of its own, so it also gets done while
    /// the app is quitting. Calls `done` there once both are gone, or after 40 seconds or so.
    func close(_ done: @escaping @Sendable () -> Void) {
        Thread.detachNewThread {
            self.shutDown()
            done()
        }
    }

    private func shutDown() {
        let point = drive.mountPoint.path
        // Unmount before stopping rclone, so no app is left waiting for a drive that stopped
        // answering. Not with diskutil: it looks inside the drive first, which hangs when the drive
        // is dead and makes macOS ask for permission. Changes not uploaded yet stay in the cache for next time.
        let started = Date()
        var askedToStop: Date?
        while Date().timeIntervalSince(started) < 40 {
            if MountInfo.isMounted(point) {
                // Takes over 10 seconds when rclone died while a file was being written.
                Self.run("/sbin/umount", ["-f", point], limit: 20)
                if !MountInfo.isMounted(point) { continue }
            } else {
                removeEmptyMountPoint()
                guard let pid else { break }
                if let asked = askedToStop {
                    if Date().timeIntervalSince(asked) > 15 { kill(pid, SIGKILL) }
                } else {
                    kill(pid, SIGTERM)
                    askedToStop = Date()
                }
            }
            usleep(100_000)
        }
        removeEmptyMountPoint()
        if pid == nil { try? FileManager.default.removeItem(at: pidFile) }
    }

    /// Without the folder, saving to a drive that isn't connected fails instead of quietly
    /// leaving the file on this Mac. A folder with files in it is kept.
    func removeEmptyMountPoint() {
        let point = drive.mountPoint.path
        guard !MountInfo.isMounted(point) else { return }
        if (try? FileManager.default.contentsOfDirectory(atPath: point)) == [".DS_Store"] {
            unlink(point + "/.DS_Store")
        }
        _ = rmdir(point)
    }

    /// Runs a tool, but gives up waiting for it after `limit` seconds. Returns what it printed.
    @discardableResult
    private static func run(_ path: String, _ arguments: [String], limit: TimeInterval) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return error.localizedDescription }
        let deadline = Date().addingTimeInterval(limit)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        guard !p.isRunning else {
            p.terminate()
            return "\((path as NSString).lastPathComponent) took too long"
        }
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func lastError() -> String? {
        guard let text = try? String(contentsOf: logFile, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n").filter { $0.contains("ERROR") || $0.contains("CRITICAL") || $0.contains("Fatal") }
        guard let last = lines.last else { return nil }
        return Rclone.cleanError(String(last))
    }

    /// Files uploading or waiting to upload, and files that failed to upload.
    func stats() async -> DriveActivity? {
        guard let url = URL(string: "http://127.0.0.1:\(rcPort)/vfs/stats") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 2)
        req.httpMethod = "POST"
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let disk = json["diskCache"] as? [String: Any] else { return nil }
        let inProgress = disk["uploadsInProgress"] as? Int ?? 0
        let queued = disk["uploadsQueued"] as? Int ?? 0
        let errored = disk["erroredFiles"] as? Int ?? 0
        return DriveActivity(uploading: inProgress + queued, errored: errored)
    }
}

enum MountInfo {
    /// True when something is mounted exactly at this path. Reads the kernel's mount table
    /// without touching the mount itself, so a drive whose rclone died can't hang the caller.
    static func isMounted(_ path: String) -> Bool {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&list, MNT_NOWAIT)
        guard count > 0, let list else { return false }
        let target = (path as NSString).standardizingPath
        for i in 0..<Int(count) {
            var entry = list[i]
            let on = withUnsafeBytes(of: &entry.f_mntonname) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if on == target { return true }
        }
        return false
    }
}
