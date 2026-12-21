// Cloud Drives as a MacMod's plug-in. Built by macmod/build_module.sh.

import Cocoa
import SwiftUI

@MainActor
@objc(MMCloudTool)
final class CloudTool: NSObject, MacModPlugin {
    static let id = "cloud"
    let toolID = CloudTool.id
    let title = "Cloud Drives"
    let symbol = "externaldrive.badge.icloud"
    let blurb = "Dropbox, Google Drive, OneDrive and network storage as drives in Finder: open a file in any app and just save."
    let canStopLive = true

    private let manager = CloudDriveManager()
    private var started = false

    func attach(host: MacModHost) { ModHost.host = host }

    func start() {
        guard !started else { return }
        started = true
        manager.start()
        if manager.drives.isEmpty { ModHost.openSettings(Self.id) }
    }

    func stop() {
        guard started else { return }
        started = false
        manager.stop()
    }

    var statusText: String { manager.statusText }
    var needsAttention: Bool { manager.needsAttention }

    func buildMenu(_ menu: NSMenu) {
        menu.addItem(ModMenu.disabled(manager.statusText))
        if !manager.drives.isEmpty { menu.addItem(.separator()) }
        for drive in manager.drives {
            let state = manager.states[drive.id] ?? .disconnected
            let item = ModMenu.item(drive.name, target: self, action: #selector(driveClicked(_:)))
            item.representedObject = drive.id.uuidString
            item.image = NSImage(systemSymbolName: drive.provider.symbol, accessibilityDescription: nil)
            item.state = state == .connected ? .on : .off
            item.toolTip = state == .connected ? "Open in Finder" : state.label
            if case .connecting = state { item.title = "\(drive.name) (connecting…)" }
            if case .failed = state { item.title = "\(drive.name) (not connected)" }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let anyOff = manager.drives.contains { manager.states[$0.id] != .connected }
        if anyOff {
            let all = ModMenu.item("Connect All", target: self, action: #selector(connectAll))
            all.isEnabled = !manager.drives.isEmpty
            menu.addItem(all)
        }
        if manager.connectedCount > 0 {
            menu.addItem(ModMenu.item("Disconnect All", target: self, action: #selector(disconnectAll)))
        }
        menu.addItem(ModMenu.item("Add Drive…", target: self, action: #selector(addDrive)))
    }

    @objc private func driveClicked(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let drive = manager.drives.first(where: { $0.id.uuidString == raw }) else { return }
        if manager.states[drive.id] == .connected {
            manager.open(drive)
        } else {
            manager.setKeepConnected(drive, true)
        }
    }

    @objc private func connectAll() { manager.connectAll() }
    @objc private func disconnectAll() {
        for d in manager.drives { manager.setKeepConnected(d, false) }
    }
    @objc private func addDrive() { ModHost.openSettings(Self.id) }

    func makeSettingsController() -> NSViewController {
        NSHostingController(rootView: CloudSettingsView(manager: manager))
    }
}
