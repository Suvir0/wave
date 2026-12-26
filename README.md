<p align="center"><img src="docs/icon.png" width="112" alt="Wave app icon"></p>
<h1 align="center">Wave</h1>
<p align="center">A Mac player for Tidal, with lyrics that light up word by word, listening stats and a look you can change.</p>

![Wave's home page, showing pinned music, mixes and recently played albums](docs/home.png)

Wave is the window you use. The official Tidal app stays hidden in the background and plays the music, so you need a Tidal subscription. Wave doesn't download songs.

> [!IMPORTANT]
> Wave is an unofficial, non-commercial project. It isn't made or approved by TIDAL. Tidal's developer terms restrict apps that work like its own, so read [Before you use it](#before-you-use-it) first.

**Contents:** [Try it](#try-it-without-an-account) · [Set up](#set-up) · [Problems](#if-something-goes-wrong) · [Features](#what-wave-can-do) · [Shortcuts](#keyboard-shortcuts) · [Privacy](#privacy) · [How it works](#how-it-works) · [Development](#development)

## Try it without an account

You can look around first with made-up music. It makes no sound and doesn't touch Tidal. You need macOS 26 or later and Apple's Command Line Tools (step 1 below).

```bash
git clone https://github.com/Suvir0/wave.git
cd wave
scripts/build-app.sh
open -n dist/Wave.app --args --sample
```

## Set up

**You need**

- A Mac with macOS 26 or later
- The [Tidal desktop app](https://tidal.com/download), installed and signed in
- A Tidal subscription

There's no ready-made download. You build Wave on your own Mac, which takes one command and doesn't need Xcode.

### 1. Install Apple's Command Line Tools

Open Terminal and run this. If they're already installed, it says so and you can move on.

```bash
xcode-select --install
```

### 2. Get Wave

```bash
git clone https://github.com/Suvir0/wave.git
cd wave
```

### 3. Get a Tidal client ID

Wave uses this ID to ask Tidal for your library. Each person needs their own, and it's free.

1. Log in to the [Tidal developer dashboard](https://developer.tidal.com/dashboard) with your normal Tidal account.
2. Create an app. Fill in its details truthfully, because Tidal shows them when you sign in.
3. In the app's settings, add this redirect address, exactly as written:

   ```text
   wave://callback
   ```

4. Turn on these scopes, which are the permissions Wave asks for:

   ```text
   user.read
   collection.read
   collection.write
   playlists.read
   playlists.write
   search.read
   recommendations.read
   ```

5. Save, then copy the **Client ID**. Wave never needs the client secret, so leave that where it is.

### 4. Give Wave the ID

Make your own copy of the example file and open it:

```bash
cp Config.example.json Config.local.json
open -e Config.local.json
```

Replace `your client ID` with the ID you copied. Keep the quotation marks, then save. Git ignores this file, so it won't be uploaded.

### 5. Build and install

```bash
scripts/build-app.sh
```

```bash
ditto dist/Wave.app /Applications/Wave.app
open /Applications/Wave.app
```

### 6. Connect your library

Click **Connect** in Wave and sign in on Tidal's page. If macOS asks about your keychain, choose **Always Allow**. That's where Wave keeps your sign-in.

If Tidal is already open, Wave may need to restart it once so the two can talk. Then pick a song.

### Updating

Quit Wave, then run this in the `wave` folder:

```bash
git pull
scripts/build-app.sh
ditto dist/Wave.app /Applications/Wave.app
```

macOS may ask for keychain and audio permission again, because each build is signed on your Mac and looks like a new app.

## If something goes wrong

| What you see | What to do |
|---|---|
| "Add your Tidal client ID to Config.local.json, then build Wave again." | The ID is missing or the file isn't valid. Redo step 4, then build and install again. The ID is copied in when Wave is built. |
| Tidal's sign-in page shows an error | Check that the redirect address is exactly `wave://callback`, that every scope in step 3 is on, and that you copied the client ID, not the secret. |
| "Wave plays through the Tidal app. Install it, then try again." | Install the [Tidal desktop app](https://tidal.com/download), open it once and sign in. |
| "Sign in to Tidal to start listening." | The Tidal app is signed out. Click **Open Tidal** and sign in there. This is separate from connecting your library. |
| "Tidal is already open. Wave needs to restart it to take control…" | Click **Restart Tidal**. Wave has to be the one that starts it. To avoid this message, open Wave first. |
| "Wave can't find Tidal's player." | Quit Tidal and Wave, then open Wave. If it started after a Tidal update, Wave may need an update too. |
| `plugin ... SwiftUIMacros ... not found` while building | Use `scripts/build-app.sh`, not `swift build`. The script picks an SDK that works without Xcode. If it still fails, update the Command Line Tools, or install Xcode. |
| Play keys on the keyboard or headphones do nothing | Turn on **Settings > Performance > Show songs in the Dynamic Island and Control Center**. It's off because it can make the whole Mac lag while music plays. Wave's own shortcuts work either way. |
| The waveform stays flat | Choose **Waveform** and turn on **Measure songs as they play** in **Settings > Player**, then allow audio recording when macOS asks. Each song fills in the first time you hear it. |
| Lyrics are early or late | Nudge the timing in **Settings > Lyrics**. For one speaker, use the Speakers button in the player. |
| No lyrics | They come from [LRCLIB](https://lrclib.net), a free community library that doesn't have every song. You can add missing ones there. |

Still stuck? [Open an issue](https://github.com/Suvir0/wave/issues) with your macOS version and what you saw. Don't include your `Config.local.json`.

## What Wave can do

![The full window view, with a cover on the left and large lyrics lighting up word by word](docs/stage.png)

**Lyrics**
- They light up word by word when LRCLIB has word timings for the song, and line by line when it doesn't.
- See them in the side panel, the full window, a floating line above other apps or the menu bar.
- Click a line to jump to it.
- With AirPlay, lyrics wait for the speaker's delay. You can fine-tune each speaker and each song.

**Playing**
- A seek bar that can show the song's real loudness.
- Smart shuffle, which spreads artists out and saves recently heard songs for later.
- A sleep timer that fades out, and queues you can save.
- A speaker picker, a mini player and a menu bar player.
- Ambient mode, which fills a display with the cover, clock and lyrics.

**Your library**
- Songs, albums, artists, playlists and Tidal's mixes, with search and a command bar.
- Pinned music, playlist folders and a search for repeated songs. Pins and folders stay on your Mac.

**Stats and sharing**
- Listening time, top songs, artists and albums, plus a recap.
- Posters, videos and lyric cards to share.
- Optional [Last.fm](https://www.last.fm) scrobbling and Discord status. Each has a short one-time setup in Settings.

**Looks**
- Colors, fonts, glass, corners, page order, player layout and more.
- Themes you can make, export and share as small files. [Themes/README.md](Themes/README.md) explains the format, and [Themes](Themes) has two to try.

![The stats page, with listening by day and time, and top songs, artists and albums](docs/stats.png)

## Keyboard shortcuts

| Keys | What they do |
|---|---|
| Space or ⌘P | Play or pause |
| ⌘→ / ⌘← | Next / previous song |
| ⌥⌘→ / ⌥⌘← | Skip ahead / back |
| ⌘↑ / ⌘↓ | Volume up / down |
| ⌘K | Command bar: search or do anything |
| ⌘L / ⌘U | Lyrics / queue |
| ⇧⌘F | Full window view |
| ⇧⌘L | Floating lyrics |
| ⇧⌘A | Ambient mode |
| ⌘S / ⌘R | Shuffle / repeat |
| ⌘D | Like this song |
| ⇧⌘S | Share |
| ⌘N | New playlist |
| ⌘[ | Back |

To control Wave from other apps, set your own keys in **Settings > Shortcuts**.

---

The rest is for anyone who wants to know more.

## Before you use it

Tidal's [developer terms](https://developer.tidal.com/documentation/guidelines/guidelines-developer-terms) allow only non-commercial apps, and don't allow apps that do substantially the same thing as Tidal's own or compete with them. They also restrict interfering with or automating the Tidal platform. Wave is a player for Tidal that controls the Tidal app, so those rules could apply to it. Tidal can limit or block a client ID, and what that means for your account is up to Tidal.

If you use Wave, that risk is yours. Get Tidal's permission before you build a product on it or hand out copies of the app. An update to the Tidal app can also break Wave at any time, because Wave relies on parts of it that Tidal doesn't document.

## Privacy

Wave has no server, analytics or ads. This is everything it talks to:

| Service | What is sent | When |
|---|---|---|
| Tidal | Your sign-in, searches and library changes | When you connect your library |
| LRCLIB | Song title, artist, album and length | When Wave looks up lyrics |
| Last.fm | What you play | Only if you connect it |
| Discord | What's playing, through the Discord app on your Mac | Only if you turn it on |

Links you share can point to song.link or album.link, which list the song on other services.

**On your Mac**

| What | Where |
|---|---|
| Tidal sign-in, Last.fm keys | Keychain, under `local.wave.player` |
| Stats, waveforms, pins, folders, themes | `~/Library/Application Support/local.wave.player/` |
| Library copy (kept for a day) and queue | `~/Library/Caches/local.wave.player/` |
| Settings | `local.wave.player` in macOS preferences |

You type your Tidal password on Tidal's own page, so Wave never sees it. For waveforms, macOS lets Wave hear only the Tidal app. It keeps 240 loudness values per song and never saves the sound.

**To remove Wave**, choose **Disconnect** in **Settings > Library and Stats**, and in **Last.fm** if you use it. Then delete the app and the two folders above.

## How it works

```mermaid
flowchart LR
    You --> Wave
    Wave -->|"library, search, playlists"| API["Tidal's web API"]
    Wave -->|"play, seek, queue"| App["Tidal app (hidden)"]
    App --> Speakers
    App -->|"position, song, volume"| Wave
    Wave -->|"lyrics"| LRCLIB
```

**Playback.** The Tidal desktop app is built on Chromium. Wave starts it hidden with Chromium's debugging port open, connects from the same Mac and adds a small script. That script passes on commands such as play and seek, and reports back the song and position. Tidal does all the decoding, so sound quality is whatever the Tidal app gives you.

**The debugging port.** It accepts connections only from your own Mac. While it's open, though, other programs on that Mac could also use it to control the Tidal app or read what's in it. Quit Tidal to close it. **Settings > Performance** can quit Tidal whenever you quit Wave.

**Library.** Wave uses Tidal's official API and signs in with OAuth and PKCE, a method made for apps that can't keep a secret. That's why it needs a client ID but no client secret. The ID isn't a password, but it is yours, so don't publish it.

**Lyrics timing.** LRCLIB gives the time each line starts and, for some songs, each word. For AirPlay, Wave reads the delay macOS reports for the speaker and holds the lyrics back to match.

**Waveforms.** Wave listens to the Tidal app through a Core Audio process tap and works out loudness as the song plays. Songs it hasn't heard have no waveform yet. It corrects for Tidal's volume, so changing the volume during a first listen can skew the shape.

**Smoothness.** By default, Wave starts Tidal without its macOS media features and hides Tidal's constantly redrawn progress bar. This avoids lag across the whole Mac while music plays. Both can be changed in **Settings > Performance**.

## Development

Wave is a Swift package with no outside dependencies. It uses SwiftUI and AppKit.

| Folder | What's in it |
|---|---|
| `Sources/WaveCore` | Tidal API and sign-in, playback, lyrics, stats, themes. No interface. |
| `Sources/Wave` | The app: windows, pages, player and settings |
| `Tests/WaveCoreTests` | Tests for `WaveCore`. They need no account or internet. |
| `Themes` | Example themes and the theme format |
| `scripts` | Building, testing and drawing the icon |

```bash
scripts/build-app.sh debug
```

```bash
scripts/test.sh
```

To run some of the tests, add a filter, such as `scripts/test.sh --filter ThemeTests`.

**Sample mode** is the quickest way to work on the interface. These options go after `--args`:

| Option | What it does |
|---|---|
| `--sample` | Made-up music, no account, no sound |
| `--screen stage` | Opens a screen: `stage`, `album`, `stats`, `queue`, `lyrics`, `songs`, `albums`, `search`, `recap`, `command`, `share`, `sharelyrics`, `sharelist` or `repeats` |
| `--settings themes` | Opens a settings page |
| `--theme Light` | `Light`, `Dark` or `Automatic` |
| `--paused` | Starts paused |

```bash
open -n dist/Wave.app --args --sample --screen stage --theme Light
```

Bug reports and pull requests are welcome. Please run the tests first, and say how you checked anything that needs a real Tidal account, because the tests can't cover that.

## License

Wave's code is under the [MIT license](LICENSE), so you can use, change and share it as long as you keep the license notice. That covers this code only. Tidal's terms still apply to anything that uses its service.

TIDAL, Last.fm and Discord are trademarks of their owners. The music and covers in the screenshots are made up.
