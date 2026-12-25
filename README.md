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

Under the hood each drive is an [rclone](https://rclone.org) `serve nfs`: rclone serves the drive over a local NFS connection and macOS mounts it with its own NFS client. No kernel extension (macFUSE) is needed. rclone (MIT licence) is downloaded from rclone.org the first time it's needed and kept in `~/Library/Application Support/MacMod's/Cloud Drives`.

## Setup

1. In MacMod's Settings, open **Cloud Drives**.
2. Click **Download rclone** (about 25 MB, once).
3. Click **Add Drive…**, pick a service and give the drive a name.
   - Dropbox, OneDrive, Box and pCloud: your browser opens to sign in. MacMod's never sees your password.
   - Google Drive: see [below](#google-drive-the-easy-way).
   - Network storage: type the server, user name and password. For SMB, type the share name (e.g. `Media`) as the Share.

## Google Drive: the easy way

In **Add Drive…**, pick Google Drive and leave **Google's own app** selected. MacMod's downloads Google's free app; install it and sign in with your Google account. Your drive then appears in Finder under Locations, and in Cloud Drives' list. You can add up to 4 accounts.

## Google Drive: use your own client ID

To connect Google Drive without Google's app, you need a client ID of your own. The one rclone used to share with everyone is over Google's limits most of the time (**"Access blocked … rate_limit_exceeded"** or **"Quota exceeded … Requests per minute"**) and [is being retired](https://rclone.org/drive/#making-your-own-client-id). Making your own is free and takes about 10 minutes, once. The same one works for all your Google drives:

1. Go to [console.cloud.google.com](https://console.cloud.google.com) and sign in with your Google account. Create a project when asked (any name, e.g. *Cloud Drives*).
2. Open [Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com) and click **Enable**.
3. Open [Google Auth Platform](https://console.cloud.google.com/auth/overview) and click **Get started**. App name: *Cloud Drives*, support email: yours. Audience: **External**. Contact email: yours. Agree and click **Create**.
4. Open [Branding](https://console.cloud.google.com/auth/branding). Google won't let you publish until this is filled in. Leave the logo and terms of service empty.
   - Under **Authorized domains**, click **Add domain** and enter `tcord360.github.io`
   - **Application home page:** `https://tcord360.github.io/MacCloud/`
   - **Application privacy policy link:** `https://tcord360.github.io/MacCloud/privacy.html`
   - Click **Save**. You can skip Google's verification.

   Then go to [Audience](https://console.cloud.google.com/auth/audience) and click **Publish app** → **Confirm**.

   If Google won't accept that, stay in **Testing**: on the Audience page, under **Test users**, add your own Google address. Everything works the same, but Google makes you sign in again every 7 days.
5. Go to **Clients** → **Create client**. Application type: **Desktop app**, name: *Cloud Drives*. Click **Create** and keep the window with the **Client ID** and **Client secret** open.
6. In MacMod's, open **Add Drive…**, pick Google Drive, choose **My own client ID**, paste both and click **Sign In…**. For a drive you already have, choose **⋯** → **Sign In Again…** instead.
7. Google says *"Google hasn't verified this app"*. That's expected: it's your own app. Click **Advanced** → **Go to Cloud Drives (unsafe)** → **Continue**.

## Use your own client ID

Dropbox, OneDrive, Box and pCloud work with the shared sign-in. If one of them ever blocks it, you can make your own app the same way; rclone explains how for [Dropbox](https://rclone.org/dropbox/#get-your-own-dropbox-app-id), [OneDrive](https://rclone.org/onedrive/#getting-your-own-client-id-and-key), [Box](https://rclone.org/box/) and [pCloud](https://rclone.org/pcloud/). Use `http://localhost:53682/` as the redirect address.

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
