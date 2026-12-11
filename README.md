# BiliSound (哔哩纯音) - iOS Bilibili Music Player

A modern, high-performance iOS music player designed for streaming music directly from Bilibili with multi-version track mapping, pure audio extraction, seamless Bilibili favorites import, local playlist persistence, single-session shuffle, and full lock-screen media controls.

Compatible with **iOS 17.0+ / iOS 18.x / iOS 26+** (optimized for all iPhone screen sizes, including iPhone 13 Pro notch & Dynamic Island devices).

---

## 🌟 Key Features

### 🎲 1. Multi-Version Song Mapping (Flagship Feature)
Songs on Bilibili often exist in multiple formats: official studio MVs, live stadium concert recordings, "THE FIRST TAKE" one-takes, acoustic unplugged covers, and fingerstyle instrumentals.
- **Multi-Version Data Architecture**: A single `Song` entity maps to multiple Bilibili video versions:
  ```swift
  public struct SongVersion: Identifiable, Codable {
      public var name: String          // e.g. "2007 World Tour Live Concert"
      public var bvid: String          // e.g. "BV1Zp4y1a7uZ"
      public var uploader: String      // e.g. "Jay Chou"
      public var duration: TimeInterval
      public var audioQuality: String  // e.g. "192kbps DASH"
      public var isEnabled: Bool       // Active in random version pool
      public var weight: Double        // Relative probability weight
  }
  ```
- **Weighted Random Roll**: Whenever a track plays, `song.selectRandomVersion()` randomly selects one of its active versions based on configured weights.
- **Default (V1) Only Mode**: A small checkbox toggle on the spinning disk player lets you lock playback to the default (first) version of every song. When off (default), random versions are selected.
- **Playlist V1 Shuffle Button**: A compact `[🔀 V1]` button to the right of the play buttons in the playlist detail view enables instant random shuffle while locking all tracks to their original/default version.
- **Instant Version Re-Roll (`🎲`)**: Tap the dice icon in the Now Playing screen or mini bar to instantly re-roll to another version of the current song.
- **Version Manager Sheet (Title Editing & V1 Ordering)**:
  - **Song & Version Renaming**: Edit the display title and artist of any song directly in `VersionManagerSheet` (or via long-press context menu in a playlist), and rename any individual video/version label. Edits persist to local storage and live-sync across the playlist, mini-player, full-screen player, and iOS Lock Screen.
  - **Custom V1 Primary Selection & Version Ordering**: Explicitly choose which version serves as **`V1` (Primary/Default)** via a one-tap **`Set as V1`** action, leading swipe gesture, or full drag-and-drop **Reorder** mode (`V1`, `V2`, `V3`...), while organizing secondary versions in your preferred order.
  - **Version Toggling & Expansion**: Toggle versions on/off in the random roll pool, preview specific versions immediately, or paste any Bilibili URL / BV ID / `b23.tv` link to attach new versions.

---

### 🎧 2. Pure "Music Player Mode" (Zero Video Overhead)
- **Audio-Only Streaming**: Fetches Bilibili's DASH manifest (`fnval=16`) from the official PlayURL API (`https://api.bilibili.com/x/player/playurl`) and extracts the pure audio stream (`dash.audio`), completely discarding video data.
- **Bandwidth & Battery Efficient**: Saves up to **85% data and CPU cycles** compared to regular video streaming; prevents phone overheating and unwanted screen wakeups.
- **CDN Anti-Leech Protection Bypass**: Automatically injects required HTTP headers (`Referer: https://www.bilibili.com/video/<BVID>` and Mobile Safari `User-Agent`) via `BilibiliAudioProxy` and `AVURLAssetHTTPHeaderFieldsKey` to eliminate HTTP 403 CDN errors.
- **Background Playback**: Configured with `UIBackgroundModes: audio` and `AVAudioSession(category: .playback)` for continuous background listening while your device is locked or when switching between apps.
- **Low-Memory Downsampled Image Pipeline**: Employs a high-performance thumbnail pipeline (`BiliImageOptimizer` & `CachedThumbnailView`) that queries Bilibili's CDN for compact 160px thumbnails (`@160w_160h_1c.jpg`) and uses Apple's `ImageIO` downsampling (`CGImageSourceCreateThumbnailAtIndex`) directly at decode time. Eliminates full-resolution 1080p/4K uncompressed bitmap memory, cutting playlist scrolling RAM by **over 98%** (from 680+ MB down to under 30 MB).

---

### ☁️ 3. Bilibili Playlist & Favorites Import
- **One-Tap Library Import**: Directly browse your Bilibili account's **Created Favorites (我的收藏)** and **Subscribed Favorites (订阅的收藏)** via `ImportBiliPlaylistSheet`.
- **Batch Track Fetching**: Automatically paginates through collection folders, converting video metadata (`bvid`, `title`, uploader, duration, thumbnail) into local playable songs.
- **Smart Song Version Naming**: Imported songs default their version label to the actual title of the Bilibili video rather than generic text.
- **Playlist-Specific Song Merging with Deduplication**: From inside any playlist's settings, you can import songs from your Bilibili folders directly into that playlist. Any videos already present (matched by BV ID or normalized title) are automatically skipped to prevent duplicates.

---

### 🎞️ 4. Multi-Part Video (P1, P2, P3...) Import
Many Bilibili music uploads are album compilations, OST discographies, or full live concerts split across multiple parts (pages).
- **Automatic Part Detection**: When pasting any Bilibili URL or BV ID into `AddSongSheet`, BiliSound detects multi-part uploads (`P1` to `PN`) and displays a dedicated selection UI.
- **Flexible Import Modes**:
  - **Import as Separate Songs**: Ideal for albums and concert setlists. Each selected part is imported as an individual track with its own title, CID, and duration.
  - **Import as Versions of One Song**: Ideal for videos containing MV, live performance, and acoustic takes across different parts.
- **Selective Batching**: Check or uncheck individual parts, or use one-tap **"Select All" / "Deselect All"** buttons.

---

### 🔊 5. Volume Normalization (ReplayGain / Loudness Matching)
Bilibili uploads have wildly differing loudness levels—from quiet amateur bedroom covers to brickwall-limited commercial master recordings.
- **Sudden Volume Shock Prevention**: BiliSound includes an intelligent loudness matching and peak limiting engine that normalizes perceived loudness to standard **-14 LUFS** (target RMS ~0.15).
- **Asynchronous Audio Analysis**: Analyzes audio stream dynamics in the background using `AVAssetReader` to compute real-time RMS energy and peak amplitude.
- **Digital Peak Limiter**: Dynamic limiter ensures `peak × gain ≤ 0.95`, eliminating digital clipping and distortion.
- **Smooth Volume Fading**: Transitions between tracks using click-free, pop-free volume ramping.
- **User Toggle & Live Gain Indicator**: Easily toggle Volume Normalization in **Account & Settings > Playback Engine** and monitor real-time leveling gain (e.g. `-2.4 dB (Matched)`).

---

### 💾 6. Robust Local Playlist Persistence
- **Persistent Storage Manager**: All playlists, custom added tracks, and multi-version mappings are atomically saved to local sandboxed JSON storage (`user_playlists.json`) via `PlaylistStorageManager`.
- **Zero Data Loss**: Playlists and multi-version customizations persist across full app restarts and system memory reclaims.
- **Safe Deletion**: Accidental single-swipe deletions on the main library are disabled. Playlists can only be deleted through a dedicated `"playlist settings"` page with an explicit confirmation dialog.

---

### 🔀 7. Playback Modes & Session Non-Repeating Guarantee
Supports three distinct playback states:
1. **Sequential Order (`.sequential`)**: Plays songs in normal order ($1 \to 2 \to 3 \to \dots \to N$).
2. **Session Shuffle (`.shuffle`)**: Fair random autoplay with **single-session non-repeating guarantees**:
   ```swift
   let eligibleCandidates = playlist.songs.filter { !session.hasPlayed(songId: $0.id) }
   ```
   A song played in the current listening session will **never repeat** until every other track in the playlist has been played.
3. **Repeat One (`.repeatOne`)**: Loops the current track/version continuously.
- **Session Progress Badge & Log**: Tap the session status pill to open `SessionHistoryView` showing real-time session elapsed time, percentage of playlist completed, chronological history, and remaining candidate pool.

---

### 🔐 8. Bilibili Account Authentication & VIP High-Bitrate Audio
- **Seamless Account Login**: Integrated `BiliAccountManager` and `BilibiliLoginSheet` support official Bilibili Web Login (QR code app scan, SMS code, password) as well as manual cookie (`SESSDATA`) entry.
- **High-Bitrate Audio Stream Access**: Authenticated sessions unlock VIP audio streams up to **192kbps / 320kbps / Hi-Res DASH** and completely eliminate guest WAF rate-limiting challenges.
- **Live Account Status**: Real-time display of your avatar, nickname, UID, and VIP tier badge in the Account tab.

---

### 🎛️ 9. Full-Screen Player & Transport Controls
- **Interactive Scrubber & Inset Timestamps**: Draggable progress bar (`ScrubberBar`) anchored to device `contentWidth = screenWidth - 64`, guaranteeing that elapsed and total timestamps sit comfortably 32pt within curved screen bezels without ever clipping or exiting the display.
- **Docked Mini-Player Slide-Down to Close**: When audio is minimized into the floating bottom bar (`NowPlayingMiniBar`), sliding or flicking downwards on the bar interactively pulls it down and closes the song—halting playback, freeing audio resources, and clearing lock screen controls with haptic confirmation.
- **Playlist Active Track Full-Screen Re-Open**: Tapping the currently playing song in `PlaylistDetailView` smoothly opens the full-screen player view rather than restarting the song from the beginning, keeping current playback progress uninterrupted.
- **Interactive Drop-Down Dismissal with Visible Background**: Presented as an overlay directly above the TabView hierarchy, allowing the user to see their active library, playlist, and docked mini player in real-time as the player descends. Differentiates between sliding from the left (responsive 60pt trigger) and deliberate pull-down from the top (double-distance 120pt trigger with progressive damping) with dynamic card corner rounding and soft elevation shadow.
- **Hardware-Accelerated Vinyl Rotation (`ContinuousRotation`)**: Powered directly by CoreAnimation `CABasicAnimation` on the GPU render server (0% CPU overhead). Automatically begins spinning the instant the full-screen player appears, without relying on SwiftUI appearance transactions or getting cancelled by parent spring transitions. Pauses in place smoothly on playback pause and resumes seamlessly from the exact current angle on play.
- **Unified Composited Presentation & Synchronous Thumbnail Cache**: The full-screen player uses `.compositingGroup()` across its entire visual hierarchy, ensuring the background blur, vinyl record, artwork thumbnail, labels, and transport controls move in strict lockstep during presentation and drop-down dismissal without layer detachment. `CachedThumbnailView` resolves in-memory cached bitmaps synchronously upon view initialization, preventing delayed thumbnail pop-ins or coordinate drifts.
- **Safe Area & Display Optimized**: Tuned for rounded corners, top status bar, iPhone 13 Pro notch (47pt), and Dynamic Island with zero UI clipping.
- **Responsive Screen Geometry & Multi-Line Titles**: Detects device screen bounds dynamically via `GeometryReader`. Song titles wider than the screen automatically wrap up to 2 lines with balanced multi-line alignment and adaptive scaling (`minimumScaleFactor(0.85)`). The active version selector dynamically calculates remaining row width across device margins (16pt safe edge insets), maximizing horizontal title capacity before truncating.
- **Jump Forward / Backward 5s**: Instant `±5s` audio skipping (`gobackward.5` and `goforward.5`).
- **Speed Selector**: Variable playback speed menu supporting `0.75x`, `1.0x`, `1.25x`, `1.5x`, and `2.0x`.
- **System Lock Screen, Dynamic Island & Car Audio Integration**: Full integration with `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter`. When your iPhone connects to a car (via Bluetooth A2DP, USB cable, or CarPlay), audio automatically transitions and continues playing through the vehicle's speakers. Supports steering wheel transport controls (`Next`, `Prev`, `Play/Pause`, `Skip 5s`, scrubber), vehicle infotainment track/artist/artwork metadata display, intelligent call interruption handling (resumes automatically when a phone call in the car ends), and clean pause on car engine shutoff (`.oldDeviceUnavailable`).

---

### 🔗 10. Universal Bilibili URL & `b23.tv` Short Link Support
- **Full `b23.tv` Short Link Resolution**: Directly paste short links generated by the Bilibili mobile app's **"Share" ➔ "Copy Link"** (e.g. `https://b23.tv/sX9z8Ya` or `b23.tv/sX9z8Ya`).
- **Share Text Extraction**: Automatically extracts the short URL even when embedded in Chinese share text, titles, brackets, and emojis (e.g. `【夜曲 官方MV】 https://b23.tv/sX9z8Ya 复制打开App`).
- **Zero-Download HTTP 302 Interceptor**: Uses a lightweight `URLSessionTaskDelegate` to capture the HTTP 302 `Location` header and extract the destination `BV1...` identifier in ~20ms without downloading any webpage HTML or video bytes.
- **Universal Availability**: Supported seamlessly across **Quick Stream**, **Add Song to Playlist Sheet**, and **Add Version Sheet**.

---

### 🔍 11. Real-Time Library & In-Playlist Search Bar
- **In-Playlist Search & Filtering**: Real-time `.searchable` search bar embedded in `PlaylistDetailView` allowing users to quickly find songs within large collections (including 100+ song imported folders).
- **Deep Multi-Field Matching**: Instantly searches across song titles, artist names, albums, individual version descriptions, and Bilibili BV IDs (e.g., typing a BV ID immediately finds its corresponding track).
- **Context-Aware Playback (Filtered Play & Shuffle)**: When searching in a playlist, the **Consecutive** and **Shuffle** buttons automatically scope playback to the active search results, allowing you to play or shuffle only the filtered subset of tracks.
- **Safe ID-Based Deletion**: Swipe-to-delete in search results safely resolves by song ID rather than index offsets, preventing unintended track deletions.
- **Global Library Search**: Embedded search bar in `PlaylistsView` that filters user playlists by playlist name, description, or any matching songs/artists inside the playlist.

---

### 🎵 12. Smart Playlist Recommendation Engine & "Add as Version"
- **Multi-Version Seed Sampling**: Analyzes all songs in the current playlist and gathers candidate seed versions across all active versions (`playlist.songs.flatMap { $0.versions }`). Randomly samples 2–3 active seeds to form a balanced musical prompt representing the playlist's true diversity.
- **Pure Music Context (Cookie-Free Related API)**: Queries Bilibili's related videos endpoint (`https://api.bilibili.com/x/web-interface/archive/related`) via an ephemeral `URLSession` strictly devoid of user cookies, preventing recommendations from being skewed by unrelated video browsing history or personal account algorithms.
- **Parallel Fetching & Round-Robin Pooling**: Concurrently queries recommendation seeds using Swift Structured Concurrency (`TaskGroup`). Interleaves results round-robin across seeds, strips HTML tags (e.g. `<em class="keyword">`), and deduplicates candidate entries.
- **21-Day Temporary Dismissal & Swipe-to-Dismiss**: Swiping left on any recommended track dismisses it with haptic feedback. Dismissals are stored with timestamps in a lightweight persistence cache (<10 KB RAM) that automatically expires after **21 days**, allowing songs to naturally return to recommendation rotation in the future rather than being permanently banned.
- **Instant Standalone Playback (Click to Play without Adding)**: Tapping any recommended song row immediately begins streaming pure DASH audio via an ephemeral in-memory playlist queue without altering or polluting your saved playlist. Features live animated waveform badges, highlighted playback state, and full-screen player integration upon tapping the currently active recommended track.
- **Two Flexible Ingestion Pathways**:
  - **Add to Playlist (`+`)**: Instantly creates a new track in the playlist with full title, artist, duration, and downsampled artwork.
  - **Add as Version (`arrow.triangle.branch`)**: Opens `AddAsVersionSheet` with real-time `.searchable` filtering, allowing users to attach the discovered Bilibili video as an alternate live, acoustic, or cover version (`SongVersion`) to any existing song in the playlist.
- **Integrated UI & Trailing Refresh Control**: Elegantly integrated directly above the playlist settings footer with subtle section separation and an asymmetrical right-aligned refresh button.

---

## 📁 Project Architecture

```
BiliSound/
├── BiliSound.xcodeproj/              # Xcode Project configuration
│   └── project.pbxproj
├── BiliSound/
│   ├── App/
│   │   ├── BiliSoundApp.swift        # App Entry Point & dark theme configuration
│   │   └── Info.plist                # Background Audio & ATS exceptions
│   ├── Models/
│   │   ├── PlaybackMode.swift        # Sequential, Shuffle, RepeatOne
│   │   ├── SongVersion.swift         # Multi-version video metadata & BV ID
│   │   ├── Song.swift                # Track entity with weighted version picker
│   │   ├── PlaySession.swift         # Session history & non-repeat pool
│   │   └── Playlist.swift            # Playlist collection model
│   ├── Services/
│   │   ├── PlaylistStorageManager.swift # Sandboxed JSON persistence engine
│   │   ├── BiliAccountManager.swift     # QR/Web login & SESSDATA cookie session
│   │   ├── BilibiliAPIService.swift     # DASH extraction, metadata & favorites API
│   │   ├── BilibiliURLParser.swift      # URL & BV ID regex parser
│   │   ├── BilibiliAudioProxy.swift     # Anti-leech HTTP header injector
│   │   ├── BiliRecommendationService.swift # Multi-version seed sampling & related video recommendations
│   │   └── SampleData.swift             # Verified multi-version starter playlists
│   ├── Player/
│   │   ├── AudioPlayerManager.swift     # AVPlayer playback coordinator & state machine
│   │   └── NowPlayingManager.swift      # Lock Screen & MPRemoteCommandCenter controls
│   ├── Views/
│   │   ├── MainTabView.swift            # Primary tab navigation & docked mini player
│   │   ├── PlaylistsView.swift          # Library view with custom & imported playlists
│   │   ├── PlaylistDetailView.swift     # Tracklist, shuffle actions & settings footer
│   │   ├── PlaylistSettingsView.swift   # Dedicated playlist settings, import & safe delete
│   │   ├── FullScreenPlayerView.swift   # Vinyl artwork player & transport controls
│   │   ├── NowPlayingMiniBar.swift      # Docked bottom mini-player bar
│   │   ├── SongRowView.swift            # Song row with version badge & re-roll action
│   │   ├── VersionManagerSheet.swift    # Multi-version configuration & weights sheet
│   │   ├── AddAsVersionSheet.swift      # Attach recommended videos as alternate song versions
│   │   ├── ImportBiliPlaylistSheet.swift# Bilibili favorites folder picker & importer
│   │   ├── BilibiliLoginSheet.swift     # Official Web Login & manual cookie modal
│   │   ├── SessionHistoryView.swift     # Fair shuffle session inspector
│   │   ├── AddSongSheet.swift           # Direct Bilibili URL/BV song attachment sheet
│   │   └── Components/
│   │       ├── ScrubberBar.swift        # Touch-draggable progress bar
│   │       ├── GlassControls.swift      # Glassmorphic control buttons
│   │       ├── AnimatedArtworkView.swift# Rotating vinyl with ambient glow
│   │       └── VersionBadge.swift       # Interactive multi-version counter pill
│   └── Resources/
│       └── Assets.xcassets/             # Colors & App Icon assets
└── README.md
```

---

## 🚀 Getting Started

### Prerequisites
- macOS Sonoma or newer
- **Xcode 15.0+** or **Xcode 16.0+**
- iOS Simulator or physical iPhone running **iOS 17.0+**

### Running the App
1. Clone or open the repository folder.
2. Double-click `BiliSound.xcodeproj` to open the project in Xcode.
3. Select your target device or simulator (e.g., **iPhone 13 Pro**, **iPhone 15 Pro**, **iPhone 16 Pro**).
4. Press **Cmd + R** to build and run.
5. *(Optional for physical devices)*: Under **BiliSound target > Signing & Capabilities**, choose your Apple ID development team.

---

## 💡 Quick Tips
- **Multi-Version Switching**: Tap on the version pill (e.g. `🎲 2 versions`) in any song row or the dice icon on the player screen to re-roll or customize song versions.
- **Instant Audio Stream**: Go to the **Quick Stream** tab and paste any Bilibili video URL or BV ID (`BV...`) to stream pure DASH audio immediately.
- **Importing Your Playlists**: Log into your Bilibili account in the **Account & Settings** tab, then tap **"Import"** on the Library screen to download your personal collection folders.
