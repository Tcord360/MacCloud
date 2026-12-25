// Settings page for Cloud Drives: the drives, adding one, and the local cache.

import SwiftUI

struct CloudSettingsView: View {
    @ObservedObject var manager: CloudDriveManager
    @State private var form: DriveForm?
    @State private var googleAccounts: [GoogleApp.Account] = []

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: manager.drives.isEmpty && !googleAccounts.isEmpty ? "Google Drive, through Google's app" : manager.statusText)
                Text("Drives appear in Finder under Locations and in your home folder under “Cloud Drives”. Open files from there in any app and just save: changes upload a few seconds after the file is closed.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                if manager.drives.isEmpty && googleAccounts.isEmpty {
                    Text("No drives yet. Add Dropbox, Google Drive, OneDrive or a network share.")
                        .foregroundStyle(.secondary)
                }
                ForEach(manager.drives) { drive in
                    DriveRow(manager: manager, drive: drive) { form = .signIn(drive) }
                }
                ForEach(googleAccounts) { GoogleAccountRow(account: $0) }
                Button {
                    form = .add
                } label: {
                    Label("Add Drive…", systemImage: "plus")
                }
            } header: {
                Text("Drives")
            }

            Section {
                Picker("Keep up to", selection: $manager.cacheGB) {
                    ForEach([5, 10, 20, 50, 100, 250], id: \.self) { Text("\($0) GB").tag($0) }
                }
                Button("Show Cache in Finder") { NSWorkspace.shared.open(CloudPaths.cache) }
            } header: {
                Text("Local copies")
            } footer: {
                Text("Files you open are kept on this Mac so they open quickly next time. The oldest are removed when the cache is full. Changes apply the next time a drive connects.")
            }

            Section {
                if manager.installing {
                    HStack { ProgressView().controlSize(.small); Text("Downloading rclone…") }
                } else if let version = manager.rcloneVersion {
                    LabeledContent("rclone", value: version)
                    if let update = manager.rcloneUpdate {
                        Button("Update rclone to \(update)") { manager.installRclone() }
                    }
                } else {
                    Text("Cloud Drives uses rclone, a free open-source tool, to talk to each service. It's downloaded from rclone.org (about 25 MB).")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Download rclone") { manager.installRclone() }
                }
                if let error = manager.installError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Engine")
            }
        }
        .formStyle(.grouped)
        .onAppear { googleAccounts = GoogleApp.accounts() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            googleAccounts = GoogleApp.accounts()
        }
        // Adding a drive takes over this page instead of opening a sheet, so there is no second
        // window that can end up behind this one. As an overlay it can't change the page's size,
        // which the Settings window takes over from the form.
        .opacity(form == nil ? 1 : 0)
        .disabled(form != nil)
        .accessibilityHidden(form != nil)
        .overlay {
            if let form { DriveFormView(manager: manager, form: form) { self.form = nil } }
        }
    }
}

private enum DriveForm: Equatable {
    case add
    case signIn(CloudDrive)
}

/// A Google account connected in Google's own app.
private struct GoogleAccountRow: View {
    let account: GoogleApp.Account

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: CloudProvider.googleDrive.symbol)
                .frame(width: 20)
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Google Drive").font(.headline)
                Text("\(account.email) · through Google's app")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open in Finder") { NSWorkspace.shared.open(account.folder) }
        }
    }
}

private struct DriveRow: View {
    @ObservedObject var manager: CloudDriveManager
    let drive: CloudDrive
    let signIn: () -> Void
    @State private var confirmRemove = false

    var body: some View {
        let state = manager.states[drive.id] ?? .disconnected
        let activity = manager.activity[drive.id]
        HStack(alignment: .top) {
            Image(systemName: drive.provider.symbol)
                .frame(width: 20)
                .foregroundStyle(color(state))
            VStack(alignment: .leading, spacing: 2) {
                Text(drive.name).font(.headline)
                Text(subtitle(state, activity))
                    .font(.caption)
                    .foregroundStyle(isFailed(state) ? .red : .secondary)
                    .lineLimit(3)
            }
            Spacer()
            Toggle("Connected", isOn: Binding(
                get: { drive.keepConnected },
                set: { manager.setKeepConnected(drive, $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
            Menu {
                Button("Open in Finder") { manager.open(drive) }.disabled(state != .connected)
                Button("Show Log") { manager.openLog(drive) }
                if drive.provider.usesBrowserSignIn {
                    Button("Sign In Again…", action: signIn).disabled(manager.signingIn)
                }
                Divider()
                Button("Remove Drive…", role: .destructive) { confirmRemove = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .confirmationDialog("Remove \(drive.name)?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { manager.remove(drive) }
        } message: {
            if (activity?.uploading ?? 0) > 0 {
                Text("\(activity?.uploading ?? 0) changed files haven't uploaded yet and would be lost. Files already in the cloud are not touched.")
            } else {
                Text("The drive disappears from this Mac. Files in the cloud are not touched.")
            }
        }
    }

    private func subtitle(_ state: MountState, _ activity: DriveActivity?) -> String {
        var parts = ["\(drive.provider.label)\(drive.folder.isEmpty ? "" : " · \(drive.folder)")"]
        if let a = activity, a.uploading > 0 { parts.append("uploading \(a.uploading)") }
        if let a = activity, a.errored > 0 { parts.append("\(a.errored) failed to upload") }
        parts.append(state.label)
        return parts.joined(separator: " · ")
    }

    private func isFailed(_ state: MountState) -> Bool {
        if case .failed = state { return true }
        return false
    }

    private func color(_ state: MountState) -> Color {
        switch state {
        case .connected: return .green
        case .connecting: return .orange
        case .failed: return .red
        case .disconnected: return .secondary
        }
    }
}

/// Adds a drive, or signs in to one again.
private struct DriveFormView: View {
    @ObservedObject var manager: CloudDriveManager
    let form: DriveForm
    let close: () -> Void
    @State private var provider: CloudProvider = .dropbox
    @State private var name = "Dropbox"
    @State private var nameEdited = false
    @State private var loaded = false
    @State private var useOwnApp = false
    @State private var useGoogleApp = true
    @State private var values: [String: String] = [:]
    @State private var folder = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(existing.map { "Sign in to \($0.name) again" } ?? "Add Drive").font(.title2.bold())
                        .padding([.top, .horizontal], 20)

                    // A plain grid of standard text fields rather than a grouped Form: grouped forms on
                    // macOS right-align their fields, so a space typed at the end of a name didn't show
                    // until the next letter.
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                        if existing == nil {
                            GridRow {
                                label("Service")
                                Picker("Service", selection: $provider) {
                                    ForEach(CloudProvider.allCases) { Text($0.label).tag($0) }
                                }
                                .labelsHidden()
                                .onChange(of: provider) { _, p in
                                    values = [:]
                                    for f in p.fields where !f.choices.isEmpty { values[f.key] = f.choices[0].value }
                                    if !nameEdited { name = p.usesBrowserSignIn ? p.label : "" }
                                    useOwnApp = p.needsOwnApp
                                    fillInOwnApp()
                                }
                            }
                            if provider == .googleDrive {
                                GridRow {
                                    label("Connect with")
                                    Picker("Connect with", selection: $useGoogleApp) {
                                        Text("Google's own app (easiest)").tag(true)
                                        Text("My own client ID").tag(false)
                                    }
                                    .labelsHidden()
                                }
                            }
                        }
                        if existing == nil && !throughGoogleApp {
                            GridRow {
                                label("Name in Finder")
                                TextField("", text: $name, prompt: Text("e.g. My Dropbox"))
                                    .frame(maxWidth: .infinity)
                                    .onChange(of: name) { _, n in
                                        if n != (provider.usesBrowserSignIn ? provider.label : "") { nameEdited = true }
                                    }
                            }
                            ForEach(provider.fields) { field in
                                GridRow {
                                    label(field.label)
                                    if !field.choices.isEmpty {
                                        Picker(field.label, selection: binding(field.key)) {
                                            ForEach(field.choices, id: \.value) { Text($0.label).tag($0.value) }
                                        }
                                        .labelsHidden()
                                    } else if field.isPassword {
                                        SecureField("", text: binding(field.key), prompt: Text(field.placeholder))
                                    } else {
                                        TextField("", text: binding(field.key), prompt: Text(field.placeholder))
                                    }
                                }
                            }
                            GridRow {
                                label(provider.folderLabel)
                                TextField("", text: $folder, prompt: Text(provider.folderPlaceholder))
                            }
                        }
                        if provider.usesBrowserSignIn && !throughGoogleApp {
                            GridRow {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                                HStack {
                                    if provider.needsOwnApp {
                                        Text("Needs your own client ID").fixedSize()
                                    } else {
                                        Toggle("Use my own client ID", isOn: $useOwnApp)
                                            .fixedSize()
                                    }
                                    if let help = provider.ownAppHelp {
                                        Link("How to get one", destination: help).font(.callout).fixedSize()
                                    }
                                }
                            }
                            if useOwnApp {
                                ForEach(provider.ownAppFields) { field in
                                    GridRow {
                                        label(field.label)
                                        if field.isPassword {
                                            SecureField("", text: binding(field.key), prompt: Text(field.placeholder))
                                        } else {
                                            TextField("", text: binding(field.key), prompt: Text(field.placeholder))
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.top, .horizontal], 20)

                    VStack(alignment: .leading, spacing: 8) {
                        if throughGoogleApp {
                            Text(GoogleApp.isInstalled
                                 ? "Open Google Drive and sign in with your Google account. To add another account, click its menu bar icon, then your profile picture."
                                 : "Google's free app puts your Drive in Finder, and you can open and save files there from any app. Download it, install it and sign in with your Google account.")
                                .font(.callout).foregroundStyle(.secondary)
                            Text("Your drive then appears in Finder under Locations and in the list here. Google's app looks after uploads, so it needs to be running.")
                                .font(.callout).foregroundStyle(.secondary)
                        } else if provider.usesBrowserSignIn {
                            Text("Your browser opens to sign in to \(provider.label). MacMod's never sees your password.")
                                .font(.callout).foregroundStyle(.secondary)
                            if provider.needsOwnApp {
                                Text("Your own client ID is free and takes about 10 minutes, once: follow “How to get one”. For more Google drives it's filled in for you.")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        if manager.signingIn {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text("Waiting for you to sign in in your browser… Blocked there? Click Cancel.")
                                if let url = manager.signInURL {
                                    Link("Open again", destination: url)
                                }
                            }
                        } else if working {
                            HStack { ProgressView().controlSize(.small); Text("Checking the drive…") }
                        }
                        if let error {
                            Text(error).foregroundStyle(.red).font(.callout)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.top, .horizontal], 20)
                }
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            HStack {
                Spacer()
                Button("Cancel") {
                    manager.cancelSignIn()
                    close()
                }
                .keyboardShortcut(.cancelAction)
                if throughGoogleApp {
                    Button(GoogleApp.isInstalled ? "Open Google Drive" : "Download…") {
                        GoogleApp.openOrDownload()
                        close()
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(provider.usesBrowserSignIn ? "Sign In…" : "Add") { add() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(working || !canAdd)
                }
            }
            .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            // Also runs when coming back from another Settings page: keep what was picked.
            for f in provider.fields where !f.choices.isEmpty && values[f.key] == nil { values[f.key] = f.choices[0].value }
            if let existing, !loaded {
                loaded = true
                name = existing.name
                nameEdited = true
                provider = existing.provider
                useOwnApp = existing.provider.needsOwnApp
                fillInOwnApp()
            }
        }
    }

    private var existing: CloudDrive? {
        if case .signIn(let drive) = form { return drive }
        return nil
    }

    private var throughGoogleApp: Bool { existing == nil && provider == .googleDrive && useGoogleApp }

    /// Fills in the client ID this drive, or another drive of the same service, already uses.
    private func fillInOwnApp() {
        let provider = provider
        guard provider.usesBrowserSignIn else { return }
        Task {
            let app = await manager.ownApp(for: provider, drive: existing)
            guard !app.isEmpty, self.provider == provider, (values["client_id"] ?? "").isEmpty else { return }
            values.merge(app) { _, new in new }
            useOwnApp = true
            useGoogleApp = false
        }
    }

    private var canAdd: Bool {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        if existing == nil && provider.folderRequired && folder.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        if useOwnApp && !provider.ownAppFields.allSatisfy({ !(values[$0.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }) {
            return false
        }
        return provider.fields.allSatisfy { $0.optional || !(values[$0.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private func label(_ text: String) -> some View {
        Text(text).gridColumnAlignment(.trailing)
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    private func add() {
        working = true
        error = nil
        Task {
            do {
                var sent = values
                if !useOwnApp { for f in provider.ownAppFields { sent[f.key] = nil } }
                if let existing {
                    try await manager.signInAgain(existing, values: sent)
                } else {
                    try await manager.addDrive(name: name, provider: provider, values: sent, folder: folder)
                }
                close()
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
