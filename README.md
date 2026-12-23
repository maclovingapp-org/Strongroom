<p align="center">
  <a href="https://macloving.app/apps/strongroom"><img src="docs/icon.png" width="128" height="128" alt="Strongroom app icon"></a>
</p>

<h1 align="center">Strongroom for Mac</h1>

<p align="center"><strong>Keep private files in encrypted vaults on your Mac, an external disk or a cloud folder.</strong></p>

<p align="center">
  <img alt="macOS: 26+" src="https://img.shields.io/badge/macOS-26%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/strongroom"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/strongroom">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Encrypted vaults for private files. Each vault is an ordinary folder that opens with your password or Touch ID. No account, no tracking.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Strongroom keeps private files in encrypted vaults. A vault is an ordinary folder of encrypted files, so it can live on this Mac, an external disk or any cloud folder you already sync. File names and contents are both encrypted, and a vault opens only with your password, or with Touch ID once you turn it on.

Browse an unlocked vault like a folder: drag files in and out, rename, move, search by name and preview with Quick Look. Open a file in its usual app and Strongroom encrypts it back into the vault each time you save. Vaults lock when you press Command-L, when the Mac sleeps or the screen locks, and after a period of inactivity.

Vaults use a published, open vault format, so the same vault also opens in other apps that support that format, on iPhone, Android, Windows and Linux. There is no back door: if you lose both the password and the recovery key, nobody can open the vault.

Use it to:

- Keep tax papers, IDs and medical records encrypted, even inside a cloud folder
- Unlock a vault with Touch ID instead of typing the password each time
- Edit a file from a vault in its usual app and have every save encrypted again
- Know a vault is locked again when you walk away from your Mac

## Features

- **Vaults anywhere:** Create a vault in any folder: on this Mac, an external disk or a cloud folder. Keep several vaults, each locked or unlocked on its own.
- **Password or Touch ID:** Unlock with the password, or turn on Touch ID for a vault. Its key then waits in the Mac's Keychain behind your fingerprint.
- **Works like a folder:** List or icon view, drag and drop in and out, New Folder, Rename, Move, Delete, search by name and Quick Look. Renames and moves can be undone.
- **Edit in place:** Open a file in its own app. Strongroom decrypts a private working copy, encrypts it back on every save and removes the copy when you are done or the vault locks.
- **Locks itself:** Lock with Command-L, when the Mac sleeps, when the screen locks, and after 5, 15, 30 or 60 idle minutes (15 by default).
- **Recovery key:** A recovery key is shown once when you make a vault, to print, save or copy. Use it to reset a forgotten password. You can also change the password at any time.
- **Integrity check:** Check a whole vault for damage. The report names any file that can no longer be decrypted.
- **Large imports:** Add big folders with real progress. Cancel at any time and resume later where it stopped.
- **Open vault format:** Vaults follow a published vault format, so they also open in other apps that support it, on iPhone, Android, Windows and Linux.

## Install

1. [Download Strongroom](https://macloving.app/download/strongroom) from macloving.app.
2. Open the disk image and drag Strongroom to Applications.
3. Open it. Strongroom checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 26 or later
- A Mac with Apple silicon
- No account needed.
- Touch ID unlock needs a Mac with Touch ID.

### Permissions

| Permission | Why |
| --- | --- |
| Folders you choose | Strongroom only reads and writes the vault folders and files you pick or drop on its window. It runs in the App Sandbox and asks for no privacy permissions. |
| Touch ID | Asked only when you unlock a vault for which you turned on Touch ID. |

## Privacy

- **Network:** Used only to check for app updates. Vault work never touches the network: no file, name, key or password is ever sent.
- **Your data:** No account, no tracking. The app keeps only its vault list (names and folder locations, no keys or passwords) and settings on this Mac. Decrypted working copies are kept in the app's own private folder, left out of Time Machine and Spotlight, and removed when a vault locks or the app quits.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### What happens if I forget my password?

Use the recovery key Strongroom showed when you made the vault to set a new password. If you lose both the password and the recovery key, nobody can open the vault, including Macloving. There is no back door.

### Can I keep a vault in a cloud folder?

Yes. A vault is an ordinary folder of encrypted files, so you can put it in any folder your cloud service syncs. The service only ever sees encrypted names and contents.

### Can I open my vaults on other devices?

Yes, with other apps that support the same open vault format. They are available for iPhone, Android, Windows and Linux. Strongroom itself is for the Mac.

### Are the files I open in other apps safe?

When you open a file, Strongroom decrypts a private working copy and removes it when you are done or the vault locks. The app you open it with may keep its own recent-files list or autosaves.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/Strongroom.git
cd Strongroom
open Strongroom.xcodeproj
```

Pick the **Strongroom** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/Strongroom/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [ArchiveKit](https://macloving.app/apps/archivekit): A focused archive studio for the Mac.
- [DietPDF](https://macloving.app/apps/dietpdf): Make PDFs smaller without losing what matters.
- [Maestro PDF](https://github.com/maclovingapp-org/maestropdf): Read, edit and sign PDFs, all on your Mac.
- [Mountwell](https://github.com/maclovingapp-org/Mountwell): Put S3 buckets, SFTP servers and WebDAV shares in Finder's sidebar and work with them like a drive.

See [all apps](https://macloving.app/apps).

## License

Strongroom is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Strongroom names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
