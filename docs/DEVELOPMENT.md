# Working on Strongroom

## What it does (version 1.0)

- Create a vault in any folder, or open an existing one (Strongroom's or Cryptomator's). Several vaults, each
  locked or unlocked on its own.
- Unlock with the password or Touch ID (the vault key waits in the Keychain behind biometrics).
- Browse an unlocked vault in list or icon view: drag files and folders in and out, New Folder, Rename, Move,
  Delete, Quick Look, search by name.
- Open a file in its own app: it is decrypted to a private working area, watched, and encrypted back into the
  vault each time it is saved. The copy is removed when you are done editing, when that app quits, and when the
  vault locks.
- Lock on demand (⌘L), when the Mac sleeps, when the screen locks, and after a period of inactivity.
- A recovery key shown once at creation (print, save or copy), password change, reset with the recovery key, and
  a full integrity check that names damaged files.
- Large imports with measured progress, Cancel, and Resume.

There is no back door. If you lose the password and the recovery key, the files are gone.

## Architecture

```
App/                     SwiftUI + AppKit app (sandboxed)
  Sources/App            entry point, menus, onboarding, Debug fixture and snapshot tools
  Sources/Model          AppModel (vault list, unlock, lock), VaultSession (browser, jobs), Job
  Sources/Services       VaultLibrary (bookmarks), BiometricStore (Keychain + Touch ID), AutoLock,
                         WorkingCopies (decrypt, watch, re-encrypt), AppSettings and paths
  Sources/Views          main window, door plate, browser, sheets, settings
  Sources/Design         DesignSystem (tokens), Controls, Glyphs
Packages/StrongroomCore  Swift package, no interface code
  CScrypt                scrypt (RFC 7914) in C
  StrongroomCrypto       AES-SIV/CMAC on CommonCrypto, AES Key Wrap, HMAC JWT, Masterkey, Base32/64
  StrongroomVault        VaultConfiguration (vault.cryptomator, masterkey.cryptomator), ContentCryptor
                         (streaming AES-GCM chunks), EncryptedVault (list, read range, write, move, delete),
                         IntegrityCheck, RecoveryKey, Importer (resumable)
```

`EncryptedVault` is a file-system-like interface (list, stat, read a range, write, create folder, move, delete),
so a Finder location (File Provider) can sit on top of it later. Everything streams; nothing reads a whole file
into memory. Writes go to a temporary file in the same folder and are renamed into place.

## Build, run, test

```bash
script/build_and_run.sh              # Debug build, launches the app
script/build_and_run.sh --fixtures   # with sample vaults (password: fixture-password), never touches real data
script/build_and_run.sh --release    # Release configuration
script/test.sh                       # core tests (Swift Testing) and app unit tests
script/test.sh --perf --big --interop  # throughput, 5 GB import journey, independent-reader check
```

Requirements: macOS 26 or later on Apple silicon, Xcode 27, XcodeGen (`project.yml` is the source of truth;
the generated project is committed). DerivedData lives in `~/Library/Developer/Xcode/DerivedData/Strongroom-local`
because the project folder is on an SMB drive.

## Permissions and data

No privacy permissions. App Sandbox with user-selected folders and bookmarks; network only for update checks.
Details in `docs/Permissions.md`. Strongroom's own data is in its container:
`~/Library/Containers/com.macloving.strongroom/Data/Library/Application Support/Strongroom/` (`vaults.json`,
`Working/` for decrypted working copies, `Imports/` for resumable imports).

## Troubleshooting

- **"Not connected"**: the disk or folder is not there. Connect it, or use Locate Vault on the door plate.
- **"Needs permission"**: macOS no longer honours the saved bookmark. Choose Folder on the door plate.
- **Touch ID turned itself off**: fingerprints changed, which invalidates the stored key by design. Unlock with
  the password and turn Touch ID on again.
- **Items that "can't be read"**: their encrypted names are damaged or come from another vault. Vault › Check
  Integrity lists them with their stored names.
- **A file opened in another app did not update**: check the status bar's "open in other apps" list for an
  error; the vault folder may be read-only or full.
- **Recovered files**: if Strongroom quit unexpectedly while a file was open elsewhere, the next unlock saves
  the edited copy as "Name (recovered)" next to the original.

## Documents

`docs/design-system.md` (the look, tokens, measured contrast), `docs/Permissions.md`, `docs/DECISIONS.md`,
`docs/design-review/`, `OWNER-TODO.md`, `LICENSES.md`, `CHANGELOG.md`.
