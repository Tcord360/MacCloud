# Cloud Drives (MacMod's tool)

A tool for [MacMod's](https://github.com/Tcord360/MacMods) that puts your cloud storage in Finder as drives, so any app can open and save files there directly.

Open Blender, pick your `.blend` file from the Dropbox drive, work, hit save. That's it: no downloading, re-uploading or deleting old copies.

**Services:** Dropbox, Google Drive, OneDrive, Box, pCloud, network shares (SMB, e.g. a NAS or another Mac), SFTP/SSH servers, WebDAV (Nextcloud, ownCloud, SharePoint) and FTP.

## How it works

- Each drive appears in Finder under **Locations** and in your home folder under **Cloud Drives**.
- Opening a file copies it into a local cache, so apps read and save at disk speed. Saves that write a temporary file and swap it in (Blender, Office, Photoshop and most others) work.
- Changes upload 5 seconds after the file is closed. MacMod's menu shows "Uploading N files…" while that's going on.
- Changes that haven't uploaded yet are kept if you quit or restart, and upload the next time the drive connects.
- Drives reconnect on their own at login, after the Mac wakes and when the network comes back.
- Files you've opened stay in the cache (20 GB by default, change it in Settings) so they open instantly next time.

Under the hood each drive is an [rclone](https://rclone.org) `nfsmount`: rclone serves the drive over a local NFS connection and macOS mounts it with its own NFS client. No kernel extension (macFUSE) is needed. rclone (MIT licence) is downloaded from rclone.org the first time it's needed and kept in `~/Library/Application Support/MacMod's/Cloud Drives`.

## Setup

1. In MacMod's Settings, open **Cloud Drives**.
2. Click **Download rclone** (about 25 MB, once).
3. Click **Add Drive…**, pick a service and give the drive a name.
   - Dropbox, Google Drive, OneDrive, Box and pCloud: your browser opens to sign in. MacMod's never sees your password.
   - Network storage: type the server, user name and password. For SMB, type the share name (e.g. `Media`) as the Share.

## Good to know

- Wait for "Uploading…" to finish before shutting the Mac down if someone else needs the file right away. Nothing is lost if you don't; it just uploads later.
- If the same file is changed on another computer while you have it open here, the last save wins.
- A file that keeps failing to upload is listed in the drive's log (Settings → ⋯ → Show Log).

## Building

`macmod/build_module.sh` builds `build/macmod/CloudDrives.macmod.zip` and `module.json`. On every push to `main`, GitHub Actions builds it and publishes both to the `macmod` release, where MacMod's picks it up.

For MacMod's itself, add to `ModuleCatalog.swift`:

```swift
ModuleSource(toolID: "cloud", name: "Cloud Drives", symbol: "externaldrive.badge.icloud",
             repo: "Tcord360/MacCloud", oldAppID: "com.tcord360.macmods.cloud", oldAppName: "Cloud Drives"),
```

and to the plug-in list in `build.sh`: `Tcord360/MacCloud CloudDrives.macmod.zip`.
