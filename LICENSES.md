# Licences

Strongroom: GPL-3.0 (see LICENSE). © 2026 Macloving, a Space Cherries LLC product.

## Third-party licences

| Component | Version | Licence | How it is used |
|---|---|---|---|
| Archivo (Omnibus-Type) | variable font from google/fonts, `ofl/archivo` | SIL Open Font License 1.1 (`App/Resources/Fonts/Archivo-OFL.txt`) | The interface typeface, bundled. |
| MaclovingKit | 1.0.0 | MIT, https://github.com/maclovingapp-org/macloving-kit | About window, updates, onboarding template. |
| Sparkle | 2.x (through MaclovingKit) | MIT | Software updates. |

No other code is bundled. Strongroom's cryptography is its own code on Apple's CryptoKit and CommonCrypto
(see docs/DECISIONS.md). It does not contain, and was not written from, Cryptomator's source code.

Used only for testing, never bundled:

| Tool | Licence | Use |
|---|---|---|
| pycryptomator (maxpat78) | MIT | An independent implementation of vault format 8. It made the test fixture in `Packages/StrongroomCore/Tests/StrongroomCoreTests/Fixtures/pycryptomator-vault` and reads Strongroom-made vaults in `script/interop-check.sh` (downloaded at run time). |
| pycryptodome | BSD / public domain | pycryptomator's dependency, installed in a temporary virtual environment by the script. |
