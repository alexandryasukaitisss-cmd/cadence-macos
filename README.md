<p align="center">
  <img src="docs/icon.png" width="120" alt="Cadence app icon">
</p>

<h1 align="center">Cadence for macOS</h1>

<p align="center">Music and RSS podcasts in one native macOS window.</p>

<p align="center"><a href="https://github.com/alexandryasukaitisss-cmd/cadence-macos/actions/workflows/ci.yml"><img src="https://github.com/alexandryasukaitisss-cmd/cadence-macos/actions/workflows/ci.yml/badge.svg" alt="ci"></a></p>

Version **0.4.2** · macOS 14 or newer. Browse your Music library without launching Music.app. Play a podcast in Cadence, interrupt it with a song, and return to the episode at its saved position.

Русская версия: [README.ru.md](README.ru.md).

![Earlier Cadence interface (demo library)](docs/preview.png)

## Quick install

```bash
brew install --cask alexandryasukaitisss-cmd/tap/cadence
```

Or download `Cadence-0.4.2-macos-arm64.zip` from [GitHub Releases](https://github.com/alexandryasukaitisss-cmd/cadence-macos/releases/latest), unzip, and move `Cadence.app` to `/Applications`.

> [!NOTE]
> **First launch on macOS (not Apple-notarized):** Prebuilt releases are ad-hoc signed, so macOS Gatekeeper will show *"Apple could not verify 'Cadence' is free of malware"* on first launch. To open it once:
> - **Without Terminal:** click **Done** (not *Move to Trash*), open **System Settings → Privacy & Security**, scroll down to **Security**, and click **Open Anyway**.
> - **Or via Terminal:** `xattr -dr com.apple.quarantine /Applications/Cadence.app`

## Open browser links in Cadence

Launch the installed **Cadence.app**, then open **Settings → Browser Links**. Enable Apple Music (`music://`, `musics://`, `itms://`, `itmss://`) or Podcasts (`podcasts://`, `podcast://`, `feed://`) and confirm any macOS prompt. Use **Restore** to select the corresponding Apple app again. This changes those schemes for the whole Mac user account, not the default web browser; other iTunes Store or feed links using the same schemes may also reach Cadence.

For ordinary `https://music.apple.com/…` and `https://podcasts.apple.com/…` links, optionally install the [Chromium browser redirector](Extras/BrowserRedirector/README.md). **Stay in browser** skips the handoff for that URL. Without the extension (including in Safari), paste a supported Apple link or an RSS feed URL into Cadence with **Open Link…** (`⌘L`).

A matched local song plays; albums and artists open in your library. Other music links open a catalog search. A podcast show link opens your subscription or subscribes to the show when a public feed is available. RSS links subscribe to their feed.

## What is in this release

- **One workspace.** Home has quick-access tiles and episodes to continue. The sidebar shows covers and four category filters; click the active filter again to show everything. The 50-point top bar has back/forward history and live search across the library, subscriptions, Apple Music and Apple Podcasts.
- **Library and artwork without a Music launch.** Cadence reads both through `iTunesLibrary.framework` (`ITLibrary`). A local snapshot and cached covers are available between launches.
- **One mixed queue.** Open **Queue | Recent** with `⌘U`. Add songs and episodes, change their order, or interrupt a podcast with a song and return. The player bar takes its tint from the cover and switches to skip and speed controls for podcasts.
- **Native podcasts.** Subscribe by RSS or from search. Cadence plays public audio with `AVPlayer` and saves episode progress locally. Open **Podcasts** in the sidebar (⌘2) to resume episodes, browse unplayed releases, revisit played history, or find shows you listened to without following. Subscriber-only episodes have an explicit **Open in Apple Podcasts** action.
- **Side A and keyboard controls.** Build a sequence of whole songs for the time you have. Use `⌘F` or `⌘K` for search, `⌘⇧K` for the command palette and `⌘⇧M` for the mini-player. Menu-bar controls, Russian/English settings and the in-app GitHub updater remain available.

## What is not in this release

Music.app still plays Apple Music tracks. When Cadence needs to launch it, it requests a hidden, nonactivating launch (`activates = false`, `hides = true`), tracks end-of-song boundaries in `PlaybackCoordinator`, and leaves an already-visible Music window alone. **Reveal in Music** explicitly brings Music forward.

There is no embedded Apple Music or Apple Podcasts web login, FairPlay DRM bypass, or two-way sync with Apple Podcasts. Cadence does not create or delete Music playlists or take over system-wide media keys.

## Requirements

- macOS 14 or newer.
- Xcode 16 or newer with Swift 5.9+ (macOS 27 / Swift 6.4 was used for the release check).
- Music.app with your library and an Apple Music subscription for subscription tracks.
- No Apple Developer account is required for a local ad-hoc build.

## Build

```sh
git clone https://github.com/alexandryasukaitisss-cmd/cadence-macos.git
cd cadence-macos
swift test --scratch-path /tmp/cadence-test
./scripts/build_app.sh
open build/Cadence.app
```

`build_app.sh` creates an ad-hoc-signed app at `build/Cadence.app`. If the checkout is inside a File Provider/iCloud folder, codesign can see Finder metadata; set an output path outside it:

```sh
CADENCE_APP_DIR="$HOME/Applications/Cadence.app" ./scripts/build_app.sh
```

The app is not notarized. If macOS Gatekeeper blocks first launch, click **Done** → **System Settings → Privacy & Security → Open Anyway**, or remove the quarantine flag:

```sh
xattr -dr com.apple.quarantine build/Cadence.app
```

## First run and local data

You can skip connecting Music during onboarding and still browse the library. Music playback requires permission to control Music.app. If you previously denied it, change **System Settings → Privacy & Security → Automation**, then connect Music again.

Cadence keeps its music snapshot, artwork cache, subscriptions and listening progress in `~/Library/Application Support/Cadence/`. If the podcast library is empty and has not been imported before, Cadence reads the local Apple Podcasts database (`MTLibrary.sqlite`) when available. Choose **Sync from Apple Podcasts** to refresh an earlier import. Cadence never writes to the Apple database or continuously syncs it. Catalog searches contact Apple; refreshing feeds and playing remote episodes contact the feed or audio host. Cadence has no account or telemetry and does not ask for your Apple Account password.

## Tests

Run `swift test --scratch-path /tmp/cadence-test` for the core tests, including playlist classification, search, mixed queue ordering, RSS parsing, and read-only import using a temporary SQLite fixture. These tests are separate from live Music playback and window checks.

Apple Music and Apple Podcasts are trademarks of Apple Inc. Cadence is independent and is not affiliated with or endorsed by Apple.

## License

MIT. See [LICENSE](LICENSE).
