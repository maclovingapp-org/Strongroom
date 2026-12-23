# Strongroom: permissions and entitlements

Strongroom asks macOS for **no privacy permissions** (no Accessibility, Full Disk Access, Screen Recording,
Input Monitoring, camera, microphone or location). It runs in the App Sandbox and only touches folders the
person picks or drops. The entitlements below are the complete list in `project.yml` (xcodegen writes
`App/Resources/Strongroom.entitlements` from it).

| Capability | Mechanism | Why | When it is used |
|---|---|---|---|
| App Sandbox | `com.apple.security.app-sandbox` | Contain the app. | Always. |
| Read and write folders the person chooses | `com.apple.security.files.user-selected.read-write` | Create a vault in a chosen folder, open an existing vault, add dropped or chosen files, save decrypted copies, move originals to the Trash. | Only for items the person picks in an open panel or drops on the window. |
| Remember vault folders | `com.apple.security.files.bookmarks.app-scope` | Security-scoped bookmarks, so a vault opens next time without picking its folder again. | Stored in the vault list in the app's container. |
| Keychain group `YOURTEAMID.com.macloving.strongroom` | `keychain-access-groups` (needs the provisioning profile Xcode embeds) | The data-protection Keychain, where a vault key waits behind Touch ID. | Only for vaults where the person turns on Touch ID. Uses `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly` and `.biometryCurrentSet`. |
| Keychain group `YOURTEAMID.com.airlystudio.macloving` | `keychain-access-groups` | MaclovingKit's shared device identity. | Only if Strongroom becomes a membership app. |
| Touch ID | `NSFaceIDUsageDescription` (Info.plist) | The system Touch ID prompt when unlocking a vault with Touch ID. Touch ID is not a privacy permission; no System Settings switch. | Only after the person turns it on per vault. |
| Outgoing network | `com.apple.security.network.client` | Sparkle update checks through MaclovingKit (and the membership sign-in if the owner makes it a membership app). | Never for vault work: no file, name, key or metadata is ever sent. |
| Sparkle installer services | `com.apple.security.temporary-exception.mach-lookup.global-name` (`-spks`, `-spki`) | Sparkle 2's documented requirement for sandboxed apps. Grants no access to data. | Only while installing an update. |
| Hardened Runtime | `ENABLE_HARDENED_RUNTIME = YES` | Required for notarization. | Always. |

Not used: Full Disk Access (a folder picker and bookmarks are enough), Accessibility, Input Monitoring, Screen
Recording, notifications, launch at login, App Groups, iCloud, File Provider (planned for a later version).

## What leaves the app's container

Nothing but the vault folders the person chose. Inside the container (`~/Library/Containers/com.macloving.strongroom/Data/Library/Application Support/Strongroom/`):

- `vaults.json`: vault names, bookmarks, the vault ID, the Touch ID choice and when it was last opened. No keys,
  no passwords, no file names.
- `Working/`: decrypted working copies of files open in other apps, Quick Look and drag copies. Excluded from
  Time Machine and Spotlight (`isExcludedFromBackup`, `.metadata_never_index`). Emptied when a vault locks and
  when the app quits. A copy left by a crash is put back into its vault as "Name (recovered)" the next time
  that vault is unlocked, then removed.
- `Imports/`: the journal of an unfinished import (source paths and which files are done), so it can resume.
- UserDefaults: settings (auto-lock, text size, list or icons, what to do with originals).

Logs never contain file contents, names, paths, passwords or keys.
