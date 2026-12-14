# BiliSound (哔哩纯音)

**A native iOS audio-streaming music player for Bilibili** — engineered in **Swift & SwiftUI** with **audio-only DASH extraction**, **multi-version track mapping**, **cookie-free graph recommendations**, and full **Lock Screen / Car Audio** integration.

> **iOS 17.0+ / iOS 18.x / iOS 26+** • **Swift 5 / Swift Concurrency** • **AVFoundation · ImageIO · MediaPlayer**

---

## 📱 Live Demo

<table>
  <tr>
    <th align="center" width="33%">Smart Recommendations & Preview</th>
    <th align="center" width="33%">Vinyl Player & Live Version Roll</th>
    <th align="center" width="33%">Title Editing & V1 Ordering</th>
  </tr>
  <tr>
    <td align="center">
      <img src="docs/media/recommendations.gif" width="235" alt="Smart Recommendations Demo" />
    </td>
    <td align="center">
      <img src="docs/media/player.gif" width="235" alt="Full-Screen Vinyl Player Demo" />
    </td>
    <td align="center">
      <img src="docs/media/versions.gif" width="235" alt="Version Manager & V1 Ordering Demo" />
    </td>
  </tr>
  <tr>
    <td align="center"><sub>Cookie-free parallel <code>TaskGroup</code> discovery • Tap to stream without adding • Swipe-to-dismiss (21-day TTL) • Map directly as Song Version</sub></td>
    <td align="center"><sub>CoreAnimation GPU vinyl rotation • Instant version re-roll • <code>V1 Only</code> lock • Interactive slide-out revealing playlist</sub></td>
    <td align="center"><sub>Rename song &amp; individual versions • One-tap <code>Set as V1</code> &amp; drag reorder • Live sync across player &amp; Lock Screen</sub></td>
  </tr>
</table>

---

## ⚡ Engineering Highlights

- **Audio-Only DASH Streaming (~85% Overhead Cut):** Parses Bilibili PlayURL manifests (`fnval=16`) to stream pure `dash.audio` via custom `AVURLAsset` `Referer` proxy headers, eliminating video decode CPU & bandwidth waste.
- **Cookie-Free Graph Recommendation Engine:** Samples 2–3 random seeds across **all active song versions**, executes parallel `TaskGroup` related-video queries on an ephemeral cookie-free `URLSession`, round-robin pools candidates with $O(1)$ deduplication, and filters against a `< 10 KB` 21-day TTL swipe-dismissal cache.
- **$O(1)$ Fair Session Shuffle:** Uses a `HashSet`-backed session history tracker (`PlaySession`) guaranteeing every track plays once before any track repeats across multi-hour listening sessions.
- **Multi-Version Song Architecture:** Maps one logical `Song` to multiple `SongVersion`s (Studio MV, Live Concert, Acoustic Cover) with weighted random selection, live re-roll (`🎲`), customizable song/version titles, and drag-and-drop `V1` primary ordering.
- **Low-Memory Imaging & Audio DSP:** `ImageIO` decode-time thumbnail downsampling cuts list scrolling RAM by **>98%** (680+ MB ➔ <30 MB); asynchronous `AVAssetReader` analysis normalizes erratic upload volumes to **-14 LUFS** with digital peak limiting (`≤ 0.95`).
- **Native Hardware & Link Support:** Interactive `CABasicAnimation` vinyl disc, mini-player slide-down close, Bluetooth A2DP / CarPlay / Lock Screen remote commands (`MPNowPlayingInfoCenter`), zero-download ~20ms `b23.tv` HTTP 302 resolution, and multi-part `P1..PN` import.

---

<details>
<summary>📖 <strong>Detailed Feature Breakdown</strong> (click to expand)</summary>

<br/>

### 🎲 1. Multi-Version Song Mapping & V1 Ordering
- **Data Model**: A single `Song` holds multiple `SongVersion` entities (each mapping to a Bilibili `bvid`, `cid`, uploader, duration, enabled flag, and probability weight).
- **Weighted Roll & V1 Only Lock**: Plays randomly from enabled versions by default, or locks strictly to `V1` (`versions[0]`) from either the Full-Screen Player (`V1 Only` checkbox) or Playlist header (`🔀 V1`).
- **Version Manager (`VersionManagerSheet`)**: Edit song display **Title** & **Artist**, rename any individual video/version, toggle active weights, preview any take, promote any version to **`V1 • Primary`**, or drag-and-drop `V1`, `V2`, `V3`... order with live sync to the player & Lock Screen.
- **Post-Save Merge into Version**: Saved a track quickly into your playlist? Convert it into a version of another song anytime via **leading swipe (`As Version`)**, **long-press (`Move to Song as Version`)**, or inside `VersionManagerSheet` (**`Pull Version from This Playlist`** / **`Move This Song into Another Song as Version`**) — automatically transferring all versions, removing the duplicate track, and preserving active playback without audio interruption.

### 🎵 2. Smart Recommendation Engine & Ephemeral Preview
- **Cross-Version Seed Sampling**: Samples 2–3 active versions across all tracks in the playlist to represent its full stylistic diversity.
- **Ephemeral Cookie-Free Queries**: Queries `/x/web-interface/archive/related` without cookies so personal watch history never skews playlist taste.
- **Click-to-Stream & Ingestion**: Tap any recommendation to stream standalone without modifying the saved playlist, swipe left to dismiss for 21 days, tap `+` to add as a new track, or tap `arrow.triangle.branch` to map into `AddAsVersionSheet`.

### 🎧 3. Audio-Only DASH, Loudness Matching & Image Pipeline
- **Pure Audio Mode**: Discards DASH video payloads and injects CDN anti-leech `Referer` / mobile `User-Agent` headers via `BilibiliAudioProxy`.
- **ReplayGain Normalization**: Computes RMS & peak amplitude asynchronously with `AVAssetReader` targeting `-14 LUFS` with smooth gain fading and peak clamping (`peak × gain ≤ 0.95`).
- **Downsampled Artwork**: `CachedThumbnailView` queries compact `@160w_160h_1c.jpg` assets and decodes directly at target size via `CGImageSourceCreateThumbnailAtIndex` with synchronous in-memory hit resolution.

### 🎛️ 4. Gestural Player, Search & Ecosystem Integration
- **Full-Screen Overlay Player**: Left-edge swipe or double-distance top pull reveals the live playlist underneath, docking into `NowPlayingMiniBar` (slide down on the mini bar to close and free player resources).
- **In-Playlist & Library Search**: Real-time `.searchable` filtering across titles, artists, albums, version names, and BV IDs; **Consecutive** and **Shuffle** automatically scope to filtered results.
- **`b23.tv` & Multi-Part Import**: Extracts short links from mobile share text via HTTP 302 `Location` interception (~20ms, zero HTML download), and detects `P1..PN` parts for batch import as tracks or versions.
- **Favorites Sync & Safe Storage**: Atomic JSON persistence (`user_playlists.json`), Bilibili QR/Web cookie login (`SESSDATA`) for VIP high-bitrate audio, and deduplicated folder import.

</details>

<details>
<summary>📁 <strong>Project Architecture</strong></summary>

```text
BiliSound/
├── BiliSound.xcodeproj/
├── docs/media/                         # README demo GIFs
├── BiliSound/
│   ├── App/
│   │   ├── BiliSoundApp.swift          # App entry point & dark theme setup
│   │   └── Info.plist                  # Background Audio & ATS config
│   ├── Models/
│   │   ├── PlaybackMode.swift          # Sequential, Shuffle, RepeatOne
│   │   ├── SongVersion.swift           # Video version metadata, BV ID & weight
│   │   ├── Song.swift                  # Track entity, V1 promotion & version picker
│   │   ├── PlaySession.swift           # O(1) HashSet non-repeat session tracker
│   │   └── Playlist.swift              # Playlist collection model
│   ├── Services/
│   │   ├── BiliRecommendationService.swift # Cookie-free TaskGroup recommendations + 21-day TTL
│   │   ├── BilibiliAPIService.swift        # DASH audio extraction, metadata & favorites
│   │   ├── BilibiliURLParser.swift         # URL, BV ID & b23.tv HTTP 302 parser
│   │   ├── BilibiliAudioProxy.swift        # AVURLAsset anti-leech header injector
│   │   ├── BiliAccountManager.swift        # QR/Web login & SESSDATA session
│   │   ├── PlaylistStorageManager.swift    # Atomic JSON persistence & deduplicated import
│   │   └── SampleData.swift                # Curated multi-version starter playlists
│   ├── Player/
│   │   ├── AudioPlayerManager.swift        # AVPlayer state machine, DSP normalization & sync
│   │   └── NowPlayingManager.swift         # Lock Screen, Control Center & Car Audio commands
│   ├── Views/
│   │   ├── MainTabView.swift               # Tab shell, Quick Stream & Settings
│   │   ├── PlaylistsView.swift             # Searchable library & Bilibili importer trigger
│   │   ├── PlaylistDetailView.swift        # Tracklist, filtered play, search & recommendations
│   │   ├── PlaylistSettingsView.swift      # Playlist folder merge & safe delete
│   │   ├── FullScreenPlayerView.swift      # GPU vinyl player, drop-down dismiss & V1 lock
│   │   ├── NowPlayingMiniBar.swift         # Docked mini-player with slide-down close
│   │   ├── VersionManagerSheet.swift       # Title/artist editor, V1 selector & version manager
│   │   ├── AddAsVersionSheet.swift         # Map recommended videos onto existing songs
│   │   ├── AddSongSheet.swift              # URL/BV/multi-part video importer
│   │   ├── ImportBiliPlaylistSheet.swift   # Bilibili favorites browser & batch importer
│   │   ├── BilibiliLoginSheet.swift        # Official Web QR/cookie sign-in modal
│   │   ├── SessionHistoryView.swift        # Live shuffle pool & play log inspector
│   │   ├── SongRowView.swift               # Track row with version badge & manager trigger
│   │   └── Components/                     # ScrubberBar, AnimatedArtworkView, GlassControls, VersionBadge
│   └── Resources/Assets.xcassets/
└── README.md
```

</details>

---

## 🚀 Getting Started

1. Clone the repository and open `BiliSound.xcodeproj` in **Xcode 15.0+** (macOS Sonoma+ / iOS 17.0+ target).
2. Select an iPhone simulator or connected device (`Signing & Capabilities` ➔ choose your Apple ID team for physical devices).
3. Press **Cmd + R** to build and run.
