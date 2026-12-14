import SwiftUI

/// Shared sheet allowing users to attach a recommended video OR merge/move a saved playlist song
/// into another song as an alternative audio version.
@MainActor
public struct AddAsVersionSheet: View {
    public enum Mode {
        case recommendation(RecommendedTrack)
        case moveSongAsVersion(sourceSong: Song)
        case pickSourceForTarget(targetSong: Song)
    }
    
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var storageManager = PlaylistStorageManager.shared
    @ObservedObject var playerManager: AudioPlayerManager
    
    public let mode: Mode
    public let playlist: Playlist
    public var onComplete: (Song?) -> Void
    public var onDismiss: () -> Void
    
    @State private var searchText: String = ""
    
    /// Backwards-compatible convenience initializer for recommendations
    public init(
        recommendedTrack: RecommendedTrack,
        playlist: Playlist,
        playerManager: AudioPlayerManager = .shared,
        onDismiss: @escaping () -> Void = {}
    ) {
        self.mode = .recommendation(recommendedTrack)
        self.playlist = playlist
        self.playerManager = playerManager
        self.onComplete = { _ in }
        self.onDismiss = onDismiss
    }
    
    public init(
        mode: Mode,
        playlist: Playlist,
        playerManager: AudioPlayerManager = .shared,
        onComplete: @escaping (Song?) -> Void = { _ in },
        onDismiss: @escaping () -> Void = {}
    ) {
        self.mode = mode
        self.playlist = playlist
        self.playerManager = playerManager
        self.onComplete = onComplete
        self.onDismiss = onDismiss
    }
    
    private var candidateSongs: [Song] {
        let allSongs = storageManager.playlists.first(where: { $0.id == playlist.id })?.songs ?? playlist.songs
        switch mode {
        case .recommendation:
            return allSongs
        case .moveSongAsVersion(let sourceSong):
            return allSongs.filter { $0.id != sourceSong.id }
        case .pickSourceForTarget(let targetSong):
            return allSongs.filter { $0.id != targetSong.id }
        }
    }
    
    private var filteredSongs: [Song] {
        let songs = candidateSongs
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return songs }
        return songs.filter { song in
            song.title.lowercased().contains(query) ||
            song.artist.lowercased().contains(query) ||
            song.versions.contains(where: { $0.name.lowercased().contains(query) || $0.bvid.lowercased().contains(query) })
        }
    }
    
    private var navigationTitleText: String {
        switch mode {
        case .recommendation:
            return "Add as Version"
        case .moveSongAsVersion:
            return "Move as Version"
        case .pickSourceForTarget:
            return "Import Version from Playlist"
        }
    }
    
    public var body: some View {
        NavigationStack {
            List {
                previewSection
                songsListSection
            }
            .listStyle(.insetGrouped)
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search by title, artist, or version..."
            )
            .navigationTitle(navigationTitleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onDismiss()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDismiss()
                        dismiss()
                    }
                }
            }
        }
    }
    
    // MARK: - Preview Section
    
    private var previewContent: (title: String, subtitle: String, coverUrl: String?, header: String, footer: String) {
        switch mode {
        case .recommendation(let track):
            return (
                title: track.title,
                subtitle: "\(track.uploader) • \(track.formattedDuration)",
                coverUrl: track.coverUrl,
                header: "Recommendation to Add",
                footer: "Select an existing song below to map this video as an alternative audio version."
            )
        case .moveSongAsVersion(let sourceSong):
            let versionSummary = "\(sourceSong.versions.count) version\(sourceSong.versions.count == 1 ? "" : "s")"
            return (
                title: sourceSong.title,
                subtitle: "\(sourceSong.artist) • \(versionSummary)",
                coverUrl: sourceSong.artworkUrl ?? sourceSong.versions.first?.picUrl,
                header: "Song to Move as Version",
                footer: "Select the target song below to absorb its version(s) and remove this duplicate playlist entry."
            )
        case .pickSourceForTarget(let targetSong):
            let versionSummary = "\(targetSong.versions.count) version\(targetSong.versions.count == 1 ? "" : "s")"
            return (
                title: targetSong.title,
                subtitle: "\(targetSong.artist) • \(versionSummary)",
                coverUrl: targetSong.artworkUrl ?? targetSong.versions.first?.picUrl,
                header: "Adding Version Into",
                footer: "Tap any song below to pull its version(s) into \"\(targetSong.title)\" and remove the extra playlist entry."
            )
        }
    }
    
    private var previewSection: some View {
        let info = previewContent
        return Section {
            HStack(spacing: 12) {
                CachedThumbnailView(urlString: info.coverUrl, targetSize: CGSize(width: 52, height: 52)) {
                    defaultSongCover
                }
                .frame(width: 52, height: 52)
                .cornerRadius(8)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(info.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    
                    Text(info.subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(info.header)
        } footer: {
            Text(info.footer)
        }
    }
    
    // MARK: - Songs List Section
    
    private var listSectionTitle: String {
        switch mode {
        case .recommendation:
            return "Songs in \(playlist.name) (\(filteredSongs.count))"
        case .moveSongAsVersion:
            return "Select Target Song (\(filteredSongs.count))"
        case .pickSourceForTarget:
            return "Select Song to Merge (\(filteredSongs.count))"
        }
    }
    
    private var emptyListMessage: String {
        switch mode {
        case .recommendation:
            return "This playlist has no songs yet."
        case .moveSongAsVersion, .pickSourceForTarget:
            return "No other songs in this playlist to merge with."
        }
    }
    
    private var songsListSection: some View {
        Section(header: Text(listSectionTitle)) {
            if candidateSongs.isEmpty {
                VStack(spacing: 6) {
                    Text(emptyListMessage)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)
            } else if filteredSongs.isEmpty {
                VStack(spacing: 6) {
                    Text("No songs match \"\(searchText)\".")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)
            } else {
                ForEach(filteredSongs) { song in
                    songSelectionRow(for: song)
                }
            }
        }
    }
    
    private func songSelectionRow(for song: Song) -> some View {
        Button(action: {
            handleSelection(song)
        }) {
            HStack(spacing: 12) {
                CachedThumbnailView(
                    urlString: song.artworkUrl ?? song.versions.first?.picUrl,
                    targetSize: CGSize(width: 46, height: 46)
                ) {
                    defaultSongCover
                }
                .frame(width: 46, height: 46)
                .cornerRadius(8)
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    
                    Text(song.artist)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    
                    HStack(spacing: 4) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 10))
                        Text("\(song.versions.count) version\(song.versions.count == 1 ? "" : "s")")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundColor(.pink)
                }
                
                Spacer()
                
                Image(systemName: "plus.circle")
                    .foregroundColor(.pink)
                    .font(.system(size: 20))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Selection Handling
    
    private func handleSelection(_ selectedSong: Song) {
        var resultTarget: Song? = nil
        
        switch mode {
        case .recommendation(let track):
            if let playlistIndex = storageManager.playlists.firstIndex(where: { $0.id == playlist.id }),
               let songIndex = storageManager.playlists[playlistIndex].songs.firstIndex(where: { $0.id == selectedSong.id }) {
                let newVersion = SongVersion(
                    name: track.title,
                    bvid: track.bvid,
                    uploader: track.uploader,
                    duration: track.duration,
                    audioQuality: "192kbps DASH",
                    picUrl: track.coverUrl,
                    isEnabled: true,
                    weight: 1.0
                )
                storageManager.playlists[playlistIndex].songs[songIndex].addVersion(newVersion)
                storageManager.playlists[playlistIndex].updatedAt = Date()
                storageManager.savePlaylists()
                let updated = storageManager.playlists[playlistIndex].songs[songIndex]
                playerManager.syncUpdatedSong(updated, in: playlist.id)
                resultTarget = updated
            }
            BiliRecommendationService.shared.dismissTrack(bvid: track.bvid)
            
        case .moveSongAsVersion(let sourceSong):
            if let mergeResult = storageManager.mergeSong(sourceSong.id, into: selectedSong.id, in: playlist.id) {
                playerManager.syncSongMerge(from: sourceSong.id, to: mergeResult.targetSong, in: mergeResult.playlist)
                resultTarget = mergeResult.targetSong
            }
            
        case .pickSourceForTarget(let targetSong):
            if let mergeResult = storageManager.mergeSong(selectedSong.id, into: targetSong.id, in: playlist.id) {
                playerManager.syncSongMerge(from: selectedSong.id, to: mergeResult.targetSong, in: mergeResult.playlist)
                resultTarget = mergeResult.targetSong
            }
        }
        
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onComplete(resultTarget)
        onDismiss()
        dismiss()
    }
    
    private var defaultSongCover: some View {
        ZStack {
            LinearGradient(
                colors: [.indigo.opacity(0.6), .purple.opacity(0.6)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: 18))
                .foregroundColor(.white.opacity(0.8))
        }
    }
}
