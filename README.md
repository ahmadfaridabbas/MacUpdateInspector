# MacUpdate Inspector (native)

A SwiftUI app for macOS 13 Ventura or later that reads what is actually installed on your Mac.

**What it shows**
- Every app in `/Applications`, `~/Applications`, and their subfolders. It can also list macOS's own apps.
- For each app: version, Apple Silicon / Intel / Universal, code signature, minimum macOS, size, and whether it came from the App Store, Homebrew or a direct download.
- Homebrew formulae and casks (if Homebrew is installed), with outdated ones highlighted.
- Real updates from three places: Homebrew, the Mac App Store, and each app's own update feed (Sparkle).
- A menu bar icon showing the number of updates.

**What it changes**
- Nothing, unless you press **Upgrade** on a Homebrew package. That runs `brew upgrade` for you.
- App Store and feed updates open the App Store, the app itself, or the download link.

## Build it

You need Xcode, or just the Command Line Tools (`xcode-select --install`).

```bash
cd MacUpdateInspector
./build-app.sh
open "build/MacUpdate Inspector.app"
```

Drag the app into **Applications** to keep it.

Or open it in Xcode: double-click `Package.swift`, choose the **MacUpdateInspector** scheme, then press ⌘R.

The app is signed ad-hoc, so it runs on the Mac that built it. To give it to other people, sign it with a Developer ID and notarize it.

## Shortcuts
- ⌘R scan
- ⇧⌘U check for updates
- ⌘, settings

## Files
| File | Purpose |
|---|---|
| `AppScanner.swift` | Reads app bundles, Mach-O architecture, code signatures, size |
| `Homebrew.swift` | `brew info --installed`, `brew outdated`, `brew upgrade`, `brew update` |
| `UpdateChecker.swift` | App Store lookup and Sparkle appcast parsing |
| `InventoryStore.swift` | App state; combines all sources |
| `*View.swift` | SwiftUI screens: Overview, Applications, Updates, Homebrew, menu bar, settings |

## Notes
- Feed checks skip beta channels.
- Some apps have no public update feed. These show no update even when one exists.
- Feeds served over plain `http://` are blocked by macOS and skipped.

## License
MIT. See [LICENSE](LICENSE). © 2026 Ahmad Farid Abbas.
