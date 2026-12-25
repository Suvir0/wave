# Wave

A macOS player for Tidal, written in Swift. Wave is the interface; the official Tidal app plays the music in the background, so you need a Tidal subscription. Wave doesn't download music.

For personal use. Tidal's developer terms restrict apps that work like its own, so get Tidal's permission before sharing it.

## Build

Needs macOS 26, Apple's Command Line Tools and the Tidal app.

1. Register an app at developer.tidal.com.
2. Create `Config.local.json` in this folder with `{ "tidalClientID": "your client ID" }`. Git ignores this file.
3. Run `scripts/build-app.sh`. The app is made at `dist/Wave.app`.

Run the tests with `scripts/test.sh`.

Themes are described in [Themes/README.md](Themes/README.md).
