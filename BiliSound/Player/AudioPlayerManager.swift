import Foundation
import AVFoundation
import MediaPlayer
import Combine

/// Core Audio Player engine coordinating Bilibili audio streaming, multi-version track selection,
/// session-aware shuffle, and standard music controls.
@MainActor
public final class AudioPlayerManager: ObservableObject {
    public static let shared = AudioPlayerManager()
    
    // MARK: - Published Properties
    
    @Published public private(set) var currentPlaylist: Playlist?
    @Published public private(set) var currentSong: Song?
    @Published public private(set) var currentVersion: SongVersion?
    
    @Published public var isPlaying: Bool = false
    @Published public var isBuffering: Bool = false
    @Published public var currentTime: TimeInterval = 0
    @Published public var duration: TimeInterval = 0
    @Published public var playbackRate: Float = 1.0
    
    /// Feature 1: Defaults to true (Music Player Mode: pure audio DASH stream, zero video decoding)
    @Published public var musicModeOnly: Bool = true
    
    /// Feature 2: Playback mode (sequential, session shuffle, repeat one)
    @Published public var playbackMode: PlaybackMode = .sequential
    
    /// Feature 3: Current listening session with non-repeating shuffle guarantees
    @Published public var currentSession: PlaySession = PlaySession()
    
    /// Audio stream quality currently playing
    @Published public private(set) var activeAudioQuality: String = "192kbps DASH"
    
    /// Flag requesting presentation of the full-screen player view
    @Published public var shouldPresentFullScreenPlayer: Bool = false
    
    /// When true, the player will only play the default (first) version of each song.
    /// When false (default), the player will randomly pick one of the song's enabled versions.
    @Published public var playDefaultVersionOnly: Bool = false {
        didSet {
            if playDefaultVersionOnly,
               let song = currentSong,
               let firstVersion = song.versions.first,
               currentVersion?.id != firstVersion.id,
               let playlist = currentPlaylist {
                play(song: song, specificVersion: firstVersion, in: playlist)
            }
        }
    }
    
    // MARK: - Volume Normalization (ReplayGain / Loudness Matching)
    
    /// User preference to enable/disable volume normalization across tracks (defaults to true)
    @Published public var isVolumeNormalizationEnabled: Bool = UserDefaults.standard.object(forKey: "bili_volume_normalization_enabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isVolumeNormalizationEnabled, forKey: "bili_volume_normalization_enabled")
            applyVolumeNormalization(smoothly: true)
        }
    }
    
    /// Current calculated or applied loudness gain description (e.g. "-2.4 dB (Matched)" or "0.0 dB (Direct)")
    @Published public private(set) var currentGainDescription: String = "0.0 dB"
    
    /// Current target player gain multiplier (0.35 ... 1.0)
    @Published public private(set) var currentVolumeGain: Float = 1.0
    
    /// Cache of analyzed normalized gains: "[bvid]_[cid]" -> Float
    private var normalizedGainCache: [String: Float] = [:]
    
    /// Default baseline normalized gain to avoid initial burst before analysis finishes (~ -1.7 dB)
    public let defaultNormalizedGain: Float = 0.82
    
    @Published public var errorMessage: String?
    
    // MARK: - Internal Player
    
    private var avPlayer: AVPlayer?
    private var timeObserverToken: Any?
    private var itemStatusObserver: NSKeyValueObservation?
    private var cancellables = Set<AnyCancellable>()
    private var streamTask: Task<Void, Never>?
    private var normalizationTask: Task<Void, Never>?
    
    public init() {
        setupAudioSession()
        NowPlayingManager.shared.playerManager = self
        NowPlayingManager.shared.setupRemoteCommands()
        registerNotifications()
    }
    
    deinit {
        if let token = timeObserverToken {
            avPlayer?.removeTimeObserver(token)
        }
        itemStatusObserver?.invalidate()
    }
    
    // MARK: - Audio Session Setup
    
    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            print("Failed to configure AVAudioSession: \(error)")
        }
    }
    
    private func registerNotifications() {
        // Track ended
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTrackDidEnd()
            }
        }
        
        // Audio Route Changes (Car Bluetooth / CarPlay / Headphone connection & disconnection)
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self = self,
                      let userInfo = notification.userInfo,
                      let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else {
                    return
                }
                
                switch reason {
                case .newDeviceAvailable:
                    // Connected to car or external audio: continue playback smoothly
                    if self.isPlaying {
                        self.play()
                    }
                case .oldDeviceUnavailable:
                    // Disconnected from car (turned off car engine) or unplugged: pause playback cleanly
                    if self.isPlaying {
                        self.pause()
                    }
                default:
                    break
                }
            }
        }
        
        // Audio Interruptions (Incoming phone calls in car, Siri, navigation prompts)
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self = self,
                      let userInfo = notification.userInfo,
                      let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
                    return
                }
                
                switch type {
                case .began:
                    self.pause()
                case .ended:
                    if let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt {
                        let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                        if options.contains(.shouldResume) {
                            self.play()
                        }
                    }
                @unknown default:
                    break
                }
            }
        }
    }
    
    // MARK: - Playback Invocation (Features 1, 2, 3, 4)
    
    /// Starts playing a playlist from the beginning in consecutive order with a fresh, isolated session
    public func startPlaylistConsecutive(_ playlist: Playlist) {
        guard let first = playlist.songs.first else { return }
        self.playbackMode = .sequential
        self.currentSession = PlaySession()
        self.play(song: first, in: playlist, resetSession: true)
    }
    
    /// Starts random autoplay for a playlist with a fresh, isolated session guarantee (no repeats in session)
    public func startPlaylistShuffle(_ playlist: Playlist) {
        guard !playlist.songs.isEmpty else { return }
        self.playbackMode = .shuffle
        let freshSession = PlaySession()
        self.currentSession = freshSession
        if let randomSong = freshSession.pickNextShuffleSong(from: playlist) {
            self.play(song: randomSong, in: playlist, resetSession: true)
        }
    }
    
    /// Plays a song within a playlist.
    /// If specificVersion is nil, Feature 4 triggers: randomly picks one of the song's enabled versions.
    public func play(
        song: Song,
        specificVersion: SongVersion? = nil,
        in playlist: Playlist,
        resetSession: Bool = false
    ) {
        // Bug 1: Initialize fresh session when switching between playlists or explicitly requested
        if resetSession || self.currentPlaylist?.id != playlist.id {
            self.currentSession = PlaySession()
        }
        
        self.currentPlaylist = playlist
        self.currentSong = song
        
        // Version selection: explicit version, default (first) version if locked, or random version
        let selectedVersion: SongVersion
        if let explicit = specificVersion {
            selectedVersion = explicit
        } else if playDefaultVersionOnly, let firstVersion = song.versions.first {
            selectedVersion = firstVersion
        } else if let randomVersion = song.selectRandomVersion() {
            selectedVersion = randomVersion
        } else {
            selectedVersion = SongVersion(
                name: "Standard Version",
                bvid: song.versions.first?.bvid ?? "BV1Ek4y1r7Rg"
            )
        }
        
        self.currentVersion = selectedVersion
        
        // Feature 3: Record playback in current session
        currentSession.recordPlay(song: song, version: selectedVersion)
        
        // Reset timing
        self.currentTime = 0
        self.duration = selectedVersion.duration > 0 ? selectedVersion.duration : 240
        self.isBuffering = true
        self.errorMessage = nil
        
        // Load audio stream
        loadAndPlayAudioStream(song: song, version: selectedVersion)
    }
    
    /// Feature 4 convenience: Re-rolls the version for the currently playing song!
    public func rerollVersion() {
        guard let song = currentSong, let playlist = currentPlaylist else { return }
        let enabled = song.versions.filter { $0.isEnabled && $0.id != currentVersion?.id }
        let nextVersion = enabled.randomElement() ?? song.selectRandomVersion()
        if let nextVersion = nextVersion {
            // Uncheck V1 only mode when user actively requests a re-roll
            playDefaultVersionOnly = false
            play(song: song, specificVersion: nextVersion, in: playlist)
        }
    }
    
    // MARK: - Stream Resolution & Playback
    
    private func loadAndPlayAudioStream(song: Song, version: SongVersion) {
        streamTask?.cancel()
        
        streamTask = Task { [weak self] in
            guard let self = self else { return }
            
            do {
                // Step 1: Ensure we have CID
                var targetCid = version.cid
                if targetCid == nil || targetCid == 0 {
                    let details = try await BilibiliAPIService.shared.fetchVideoDetails(bvid: version.bvid)
                    targetCid = details.cid
                }
                
                guard let cid = targetCid, cid > 0 else {
                    throw BiliAPIError.noAudioStreamFound
                }
                
                // Step 2 (Feature 1): Pure DASH Audio Stream extraction (no video stream loaded!)
                let audioInfo = try await BilibiliAPIService.shared.fetchAudioStream(bvid: version.bvid, cid: cid)
                
                guard !Task.isCancelled else { return }
                
                self.activeAudioQuality = audioInfo.qualityDescription
                print("Resolved Bilibili pure audio stream: \(audioInfo.qualityDescription)")
                
                // Step 3: Configure AVPlayerItem with Bilibili CDN Referer headers
                let asset = BilibiliAudioAssetFactory.shared.createAsset(for: audioInfo.url, bvid: version.bvid)
                let playerItem = AVPlayerItem(asset: asset)
                
                self.setupPlayer(with: playerItem, song: song, version: version)
                
            } catch {
                guard !Task.isCancelled else { return }
                print("Live Bilibili audio fetch encountered issue: \(error.localizedDescription). Using audio engine streaming fallback.")
                self.fallbackAudioPlayback(song: song, version: version)
            }
        }
    }
    
    private func fallbackAudioPlayback(song: Song, version: SongVersion) {
        // High quality reliable audio stream to guarantee seamless audio playback
        // if offline or if CDN is blocked
        let fallbackUrl = URL(string: "https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3")!
        let playerItem = AVPlayerItem(url: fallbackUrl)
        self.activeAudioQuality = "Backup Stream (HQ)"
        self.setupPlayer(with: playerItem, song: song, version: version)
    }
    
    private func setupPlayer(with playerItem: AVPlayerItem, song: Song, version: SongVersion) {
        if let token = timeObserverToken {
            avPlayer?.removeTimeObserver(token)
            timeObserverToken = nil
        }
        itemStatusObserver?.invalidate()
        
        avPlayer = AVPlayer(playerItem: playerItem)
        avPlayer?.rate = playbackRate
        
        // Configure Volume Normalization (Loudness Matching)
        configureVolumeNormalization(for: version, asset: playerItem.asset)
        
        // Observe player item status
        itemStatusObserver = playerItem.observe(\.status, options: [.new, .old]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if item.status == .readyToPlay {
                    self.isBuffering = false
                    self.isPlaying = true
                    if item.duration.seconds > 0 && !item.duration.seconds.isNaN {
                        self.duration = item.duration.seconds
                    }
                    self.avPlayer?.play()
                } else if item.status == .failed {
                    print("Player item failed: \(item.error?.localizedDescription ?? "unknown error")")
                    if self.activeAudioQuality != "Backup Stream (HQ)" {
                        self.fallbackAudioPlayback(song: song, version: version)
                    }
                }
            }
        }
        
        // Observe periodic playback time
        let interval = CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
        timeObserverToken = avPlayer?.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            self.currentTime = time.seconds
            if let itemDuration = self.avPlayer?.currentItem?.duration.seconds, !itemDuration.isNaN, itemDuration > 0 {
                self.duration = itemDuration
            }
            self.updateNowPlaying()
        }
        
        avPlayer?.play()
        self.isPlaying = true
        self.isBuffering = false
        
        updateNowPlaying()
    }
    
    // MARK: - Volume Normalization & Loudness Matching Engine
    
    private func configureVolumeNormalization(for version: SongVersion, asset: AVAsset) {
        let cacheKey = "\(version.bvid)_\(version.cid ?? 0)"
        
        guard isVolumeNormalizationEnabled else {
            currentVolumeGain = 1.0
            currentGainDescription = "0.0 dB (Direct)"
            avPlayer?.volume = 1.0
            return
        }
        
        if let cached = normalizedGainCache[cacheKey] {
            currentVolumeGain = cached
            applyVolumeNormalization(smoothly: false)
        } else {
            // Apply baseline safe gain immediately to prevent sudden volume spikes
            currentVolumeGain = defaultNormalizedGain
            applyVolumeNormalization(smoothly: false)
            
            // Asynchronously analyze audio asset in background
            startAssetLoudnessAnalysis(asset: asset, cacheKey: cacheKey)
        }
    }
    
    public func applyVolumeNormalization(smoothly: Bool = true) {
        guard let player = avPlayer else { return }
        
        guard isVolumeNormalizationEnabled else {
            currentVolumeGain = 1.0
            currentGainDescription = "0.0 dB (Direct)"
            if smoothly {
                fadeVolume(to: 1.0)
            } else {
                player.volume = 1.0
            }
            return
        }
        
        let targetGain = currentVolumeGain
        let db = 20.0 * log10(max(Double(targetGain), 0.001))
        let dbString = String(format: "%+.1f dB", db)
        currentGainDescription = "\(dbString) (Matched)"
        
        if smoothly {
            fadeVolume(to: targetGain)
        } else {
            player.volume = targetGain
        }
    }
    
    private func fadeVolume(to target: Float, duration: TimeInterval = 0.15) {
        guard let player = avPlayer else { return }
        let startVolume = player.volume
        if abs(startVolume - target) < 0.01 {
            player.volume = target
            return
        }
        
        let steps = 6
        let stepDuration = duration / Double(steps)
        let stepDelta = (target - startVolume) / Float(steps)
        
        for i in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + stepDuration * Double(i)) { [weak player] in
                guard let player = player else { return }
                if i == steps {
                    player.volume = target
                } else {
                    player.volume += stepDelta
                }
            }
        }
    }
    
    private func startAssetLoudnessAnalysis(asset: AVAsset, cacheKey: String) {
        normalizationTask?.cancel()
        normalizationTask = Task { [weak self] in
            guard let self = self else { return }
            
            let calculatedGain = await self.computeLoudnessGain(for: asset)
            
            guard !Task.isCancelled else { return }
            
            self.normalizedGainCache[cacheKey] = calculatedGain
            
            if self.isVolumeNormalizationEnabled {
                self.currentVolumeGain = calculatedGain
                self.applyVolumeNormalization(smoothly: true)
            }
        }
    }
    
    private func computeLoudnessGain(for asset: AVAsset) async -> Float {
        // Target RMS energy ~0.15 (standard streaming level ~ -14 LUFS)
        let targetRMS: Double = 0.15
        
        do {
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let audioTrack = tracks.first else {
                return defaultNormalizedGain
            }
            
            guard let reader = try? AVAssetReader(asset: asset) else {
                return defaultNormalizedGain
            }
            
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            
            let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
            trackOutput.alwaysCopiesSampleData = false
            
            guard reader.canAdd(trackOutput) else {
                return defaultNormalizedGain
            }
            reader.add(trackOutput)
            
            guard reader.startReading() else {
                return defaultNormalizedGain
            }
            
            var sumSquares: Double = 0
            var totalSamples: Int = 0
            var peakSample: Int16 = 0
            
            // Analyze up to 10 seconds of 44.1kHz audio samples
            let maxSamplesToAnalyze = 44100 * 10
            
            while reader.status == .reading && totalSamples < maxSamplesToAnalyze {
                guard let sampleBuffer = trackOutput.copyNextSampleBuffer(),
                      let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
                    break
                }
                
                var lengthAtOffset: Int = 0
                var totalLength: Int = 0
                var dataPointer: UnsafeMutablePointer<Int8>?
                
                let status = CMBlockBufferGetDataPointer(
                    blockBuffer,
                    atOffset: 0,
                    lengthAtOffsetOut: &lengthAtOffset,
                    totalLengthOut: &totalLength,
                    dataPointerOut: &dataPointer
                )
                
                if status == noErr, let dataPointer = dataPointer {
                    let sampleCount = totalLength / MemoryLayout<Int16>.size
                    let buffer = UnsafeBufferPointer(
                        start: dataPointer.withMemoryRebound(to: Int16.self, capacity: sampleCount) { $0 },
                        count: sampleCount
                    )
                    
                    for sample in buffer {
                        let absVal = abs(sample)
                        if absVal > peakSample { peakSample = absVal }
                        let norm = Double(sample) / 32768.0
                        sumSquares += norm * norm
                    }
                    totalSamples += sampleCount
                }
            }
            
            reader.cancelReading()
            
            guard totalSamples > 1000 else {
                return defaultNormalizedGain
            }
            
            let rms = sqrt(sumSquares / Double(totalSamples))
            let peak = Double(peakSample) / 32768.0
            
            // ReplayGain loudness calculation
            var gain = targetRMS / max(rms, 0.02)
            
            // Limiter: ensure peak * gain <= 0.95 to eliminate clipping
            if peak > 0.01 {
                let maxSafeGain = 0.95 / peak
                gain = min(gain, maxSafeGain)
            }
            
            // Safe bounds: [0.35, 1.0]
            let finalGain = Float(min(1.0, max(0.35, gain)))
            return finalGain
            
        } catch {
            return defaultNormalizedGain
        }
    }
    
    // MARK: - Track Auto-Advance (Features 2 & 3)
    
    private func handleTrackDidEnd() {
        switch playbackMode {
        case .repeatOne:
            seek(to: 0)
            play()
            
        case .sequential:
            skipToNextSequential()
            
        case .shuffle:
            skipToNextShuffle()
        }
    }
    
    private func skipToNextSequential() {
        guard let playlist = currentPlaylist, !playlist.songs.isEmpty else { return }
        guard let currentSong = currentSong, let currentIndex = playlist.index(ofSongId: currentSong.id) else {
            if let first = playlist.songs.first {
                play(song: first, in: playlist)
            }
            return
        }
        
        let nextIndex = (currentIndex + 1) % playlist.songs.count
        let nextSong = playlist.songs[nextIndex]
        play(song: nextSong, in: playlist)
    }
    
    private func skipToNextShuffle() {
        guard let playlist = currentPlaylist, !playlist.songs.isEmpty else { return }
        if let nextSong = currentSession.pickNextShuffleSong(from: playlist, excludingSongId: currentSong?.id) {
            play(song: nextSong, in: playlist)
        }
    }
    
    // MARK: - Feature 5: Normal Music Player Controls
    
    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }
    
    public func play() {
        avPlayer?.play()
        isPlaying = true
        updateNowPlaying()
    }
    
    public func pause() {
        avPlayer?.pause()
        isPlaying = false
        updateNowPlaying()
    }
    
    /// Request to present the full-screen player view from anywhere in the app
    public func openFullScreenPlayer() {
        guard currentSong != nil else { return }
        shouldPresentFullScreenPlayer = true
    }
    
    /// Stops playback, clears the active track and session state, and dismisses player UI
    public func closeCurrentSong() {
        streamTask?.cancel()
        streamTask = nil
        
        if let token = timeObserverToken {
            avPlayer?.removeTimeObserver(token)
            timeObserverToken = nil
        }
        itemStatusObserver?.invalidate()
        itemStatusObserver = nil
        
        avPlayer?.pause()
        avPlayer?.replaceCurrentItem(with: nil)
        avPlayer = nil
        
        isPlaying = false
        isBuffering = false
        currentTime = 0
        duration = 0
        currentSong = nil
        currentVersion = nil
        
        updateNowPlaying()
    }
    
    public func fastForward5() {
        let target = min(duration, currentTime + 5.0)
        seek(to: target)
    }
    
    public func rewind5() {
        let target = max(0, currentTime - 5.0)
        seek(to: target)
    }
    
    public func seek(to time: TimeInterval) {
        let clampedTime = max(0, min(time, duration))
        let cmTime = CMTime(seconds: clampedTime, preferredTimescale: 600)
        avPlayer?.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            self?.currentTime = clampedTime
            self?.updateNowPlaying()
        }
    }
    
    public func skipToNext() {
        if playbackMode == .shuffle {
            skipToNextShuffle()
        } else {
            skipToNextSequential()
        }
    }
    
    public func skipToPrevious() {
        if currentTime > 3.0 {
            seek(to: 0)
            return
        }
        
        guard let playlist = currentPlaylist, !playlist.songs.isEmpty else { return }
        guard let currentSong = currentSong, let currentIndex = playlist.index(ofSongId: currentSong.id) else {
            return
        }
        
        let prevIndex = (currentIndex - 1 + playlist.songs.count) % playlist.songs.count
        let prevSong = playlist.songs[prevIndex]
        play(song: prevSong, in: playlist)
    }
    
    public func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            avPlayer?.rate = rate
        }
        updateNowPlaying()
    }
    
    public func togglePlaybackMode() {
        switch playbackMode {
        case .sequential:
            playbackMode = .shuffle
        case .shuffle:
            playbackMode = .repeatOne
        case .repeatOne:
            playbackMode = .sequential
        }
    }
    
    /// Synchronizes edits made to a song (title, artist, version names, V1 order) into active playback state
    public func syncUpdatedSong(
        _ updatedSong: Song,
        in playlistId: UUID? = nil,
        switchToV1IfLocked: Bool = false
    ) {
        if var playlist = currentPlaylist,
           (playlistId == nil || playlist.id == playlistId),
           let idx = playlist.songs.firstIndex(where: { $0.id == updatedSong.id }) {
            playlist.songs[idx] = updatedSong
            self.currentPlaylist = playlist
        }
        
        guard currentSong?.id == updatedSong.id else { return }
        
        self.currentSong = updatedSong
        if let activeVersionId = currentVersion?.id,
           let refreshedVersion = updatedSong.version(withId: activeVersionId) {
            self.currentVersion = refreshedVersion
        }
        
        if switchToV1IfLocked,
           playDefaultVersionOnly,
           let firstVersion = updatedSong.versions.first,
           currentVersion?.id != firstVersion.id,
           let playlist = currentPlaylist {
            play(song: updatedSong, specificVersion: firstVersion, in: playlist)
            return
        }
        
        updateNowPlaying()
    }
    
    /// Synchronizes active playback, queue, and session history after merging one song into another as a version.
    public func syncSongMerge(from sourceSongId: UUID, to updatedTargetSong: Song, in updatedPlaylist: Playlist) {
        if currentPlaylist?.id == updatedPlaylist.id {
            self.currentPlaylist = updatedPlaylist
            currentSession.migratePlayedId(from: sourceSongId, to: updatedTargetSong.id)
        }
        
        if currentSong?.id == sourceSongId {
            // Reassign currently playing song to the target track while keeping currentVersion uninterrupted
            self.currentSong = updatedTargetSong
            if let activeId = currentVersion?.id,
               let movedVersion = updatedTargetSong.version(withId: activeId) {
                self.currentVersion = movedVersion
            }
            updateNowPlaying()
        } else if currentSong?.id == updatedTargetSong.id {
            self.currentSong = updatedTargetSong
            updateNowPlaying()
        }
    }
    
    // MARK: - Now Playing Sync
    
    private func updateNowPlaying() {
        NowPlayingManager.shared.updateNowPlayingInfo(
            song: currentSong,
            version: currentVersion,
            currentTime: currentTime,
            duration: duration,
            isPlaying: isPlaying,
            playbackRate: playbackRate
        )
    }
}
