import SwiftUI

/// Creates a bounds-safe Binding to a song inside PlaylistStorageManager so deletions or merges
/// while a management sheet is dismissing never trigger out-of-bounds array indexing.
@MainActor
public func safeStoredSongBinding(for fallback: Song, in playlistId: UUID) -> Binding<Song> {
    Binding(
        get: {
            PlaylistStorageManager.shared.playlists
                .first(where: { $0.id == playlistId })?
                .songs.first(where: { $0.id == fallback.id }) ?? fallback
        },
        set: { updated in
            guard let pIdx = PlaylistStorageManager.shared.playlists.firstIndex(where: { $0.id == playlistId }),
                  let sIdx = PlaylistStorageManager.shared.playlists[pIdx].songs.firstIndex(where: { $0.id == fallback.id }) else {
                return
            }
            PlaylistStorageManager.shared.playlists[pIdx].songs[sIdx] = updated
        }
    )
}

/// Feature 4: Sheet to edit song/version titles, choose V1 & version order, toggle, play, and add video versions
@MainActor
public struct VersionManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var playerManager: AudioPlayerManager
    @ObservedObject private var storageManager = PlaylistStorageManager.shared
    
    @Binding var song: Song
    let playlist: Playlist
    
    // Metadata editing drafts (avoid per-keystroke disk writes)
    @State private var songTitleDraft: String = ""
    @State private var songArtistDraft: String = ""
    @FocusState private var focusedField: EditField?
    
    // Version renaming alert state
    @State private var renameTargetVersionId: UUID?
    @State private var versionRenameDraft: String = ""
    @State private var showingRenameVersionAlert: Bool = false
    
    // Reorder mode
    @State private var editMode: EditMode = .inactive
    
    // Playlist merge sheet
    @State private var activeMergeSheet: MergeSheetType?
    @State private var wasMergedOut: Bool = false
    
    // Add version form
    @State private var newVersionBvid: String = ""
    @State private var newVersionName: String = ""
    @State private var isLoadingInfo: Bool = false
    @State private var errorMessage: String?
    
    private enum MergeSheetType: String, Identifiable {
        case pickSource
        case moveTarget
        var id: String { rawValue }
    }
    
    private enum EditField: Hashable {
        case songTitle
        case songArtist
    }
    
    public init(song: Binding<Song>, playlist: Playlist, playerManager: AudioPlayerManager = .shared) {
        self._song = song
        self.playlist = playlist
        self.playerManager = playerManager
    }
    
    private var livePlaylist: Playlist {
        storageManager.playlists.first(where: { $0.id == playlist.id }) ?? playlist
    }
    
    private var isStoredPlaylist: Bool {
        storageManager.playlists.contains(where: { $0.id == playlist.id })
    }
    
    private var hasUnsavedMetadataChanges: Bool {
        let trimmedTitle = songTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = songArtistDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleChanged = !trimmedTitle.isEmpty && trimmedTitle != song.title
        let artistChanged = !trimmedArtist.isEmpty && trimmedArtist != song.artist
        return titleChanged || artistChanged
    }
    
    public var body: some View {
        NavigationStack {
            List {
                songDetailsSection
                
                versionsSection
                
                addVersionSection
                
                if isStoredPlaylist && livePlaylist.songs.count > 1 {
                    organizeTrackSection
                }
                
                quickRollSection
            }
            .environment(\.editMode, $editMode)
            .navigationTitle(song.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        finishAndDismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                songTitleDraft = song.title
                songArtistDraft = song.artist
            }
            .onChange(of: focusedField) { _, newValue in
                if newValue == nil {
                    commitMetadataDrafts()
                }
            }
            .onChange(of: song) { _, updated in
                guard !wasMergedOut else { return }
                playerManager.syncUpdatedSong(updated, in: playlist.id)
            }
            .onDisappear {
                guard !wasMergedOut else { return }
                commitMetadataDrafts()
                playerManager.syncUpdatedSong(song, in: playlist.id, switchToV1IfLocked: true)
            }
            .sheet(item: $activeMergeSheet) { sheetType in
                switch sheetType {
                case .pickSource:
                    AddAsVersionSheet(
                        mode: .pickSourceForTarget(targetSong: song),
                        playlist: livePlaylist,
                        playerManager: playerManager,
                        onDismiss: { activeMergeSheet = nil }
                    )
                case .moveTarget:
                    AddAsVersionSheet(
                        mode: .moveSongAsVersion(sourceSong: song),
                        playlist: livePlaylist,
                        playerManager: playerManager,
                        onComplete: { updatedTarget in
                            if updatedTarget != nil {
                                wasMergedOut = true
                                dismiss()
                            }
                        },
                        onDismiss: { activeMergeSheet = nil }
                    )
                }
            }
            .alert("Rename Version", isPresented: $showingRenameVersionAlert) {
                TextField("Version title", text: $versionRenameDraft)
                Button("Save") {
                    if let targetId = renameTargetVersionId {
                        applyVersionRename(id: targetId, to: versionRenameDraft)
                    }
                    renameTargetVersionId = nil
                }
                Button("Cancel", role: .cancel) {
                    renameTargetVersionId = nil
                }
            } message: {
                Text("Enter a new display title for this version or video.")
            }
        }
    }
    
    // MARK: - Sections
    
    private var songDetailsSection: some View {
        Section {
            metadataFieldRow(label: "Title", placeholder: "Song Title", text: $songTitleDraft, field: .songTitle)
            metadataFieldRow(label: "Artist", placeholder: "Artist", text: $songArtistDraft, field: .songArtist)
        } header: {
            HStack {
                Text("Song Details")
                Spacer()
                if hasUnsavedMetadataChanges {
                    Button("Save") {
                        focusedField = nil
                        commitMetadataDrafts()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.pink)
                    .textCase(nil)
                }
            }
        } footer: {
            Text("Edit the song title or artist shown in your playlist and player, or rename individual video versions below.")
        }
    }
    
    @ViewBuilder
    private func metadataFieldRow(label: String, placeholder: String, text: Binding<String>, field: EditField) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .frame(width: 52, alignment: .leading)
            
            TextField(placeholder, text: text)
                .focused($focusedField, equals: field)
                .submitLabel(.done)
                .onSubmit {
                    focusedField = nil
                    commitMetadataDrafts()
                }
            
            if focusedField == field && !text.wrappedValue.isEmpty {
                Button(action: { text.wrappedValue = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary.opacity(0.6))
                }
                .buttonStyle(.borderless)
            }
        }
    }
    
    private var versionsSection: some View {
        Section {
            ForEach($song.versions) { $version in
                let index = song.versions.firstIndex(where: { $0.id == version.id }) ?? 0
                versionRow(for: $version, at: index)
                    .deleteDisabled(song.versions.count <= 1)
            }
            .onMove(perform: moveVersions)
            .onDelete(perform: deleteVersions)
        } header: {
            HStack {
                Text("Versions (\(song.versions.count))")
                Spacer()
                if song.versions.count > 1 {
                    Button(action: {
                        withAnimation {
                            editMode = (editMode == .active) ? .inactive : .active
                        }
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: editMode == .active ? "checkmark" : "arrow.up.arrow.down")
                                .font(.caption2.weight(.bold))
                            Text(editMode == .active ? "Done" : "Reorder")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundColor(.pink)
                    }
                    .textCase(nil)
                }
            }
        } footer: {
            Text("V1 is the primary version (played when 'V1 Only' is active). Other versions (V2, V3...) are included in random rolls when enabled. Swipe right or tap Set as V1 to pick V1, or tap Reorder to drag versions into order.")
        }
    }
    
    private var addVersionSection: some View {
        Section(header: Text("Add Another Bilibili Version")) {
            TextField("Bilibili URL, BV ID, or b23.tv link", text: $newVersionBvid)
                .autocapitalization(.none)
                .disableAutocorrection(true)
            
            TextField("Version Label (e.g. Live Concert, Acoustic)", text: $newVersionName)
            
            if let error = errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
            }
            
            Button(action: addVersionFromBili) {
                HStack {
                    if isLoadingInfo {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else {
                        Image(systemName: "plus.circle.fill")
                    }
                    Text("Fetch & Add Version")
                }
            }
            .disabled(newVersionBvid.isEmpty || isLoadingInfo)
            
            if isStoredPlaylist && livePlaylist.songs.count > 1 {
                Button(action: { activeMergeSheet = .pickSource }) {
                    HStack {
                        Image(systemName: "text.badge.plus")
                        Text("Pull Version from This Playlist")
                    }
                    .foregroundColor(.pink)
                }
            }
        }
    }
    
    private var organizeTrackSection: some View {
        Section {
            Button(action: { activeMergeSheet = .moveTarget }) {
                HStack {
                    Image(systemName: "arrow.triangle.branch")
                    Text("Move This Song into Another Song as Version")
                }
                .foregroundColor(.pink)
            }
        } header: {
            Text("Organize Track")
        } footer: {
            Text("Saved this song directly to your playlist earlier? Move all of its versions into an existing song and remove this duplicate entry.")
        }
    }
    
    private var quickRollSection: some View {
        Section {
            Button(action: {
                commitMetadataDrafts()
                if let randomV = song.selectRandomVersion() {
                    playerManager.play(song: song, specificVersion: randomV, in: playlist)
                    dismiss()
                }
            }) {
                HStack {
                    Spacer()
                    Image(systemName: "dice")
                    Text("Roll & Play Random Version Now")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .foregroundColor(.pink)
        } footer: {
            Text("When this song plays normally, BiliSound randomly selects one of the enabled versions above.")
        }
    }
    
    // MARK: - Version Row
    
    private func versionRow(for versionBinding: Binding<SongVersion>, at index: Int) -> some View {
        let version = versionBinding.wrappedValue
        let isV1 = (index == 0)
        let isCurrentlyPlaying = playerManager.currentSong?.id == song.id && playerManager.currentVersion?.id == version.id
        
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    // Role & Now Playing Badges
                    HStack(spacing: 6) {
                        HStack(spacing: 3) {
                            if isV1 {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 8))
                            }
                            Text(isV1 ? "V1 • Primary" : "V\(index + 1)")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(isV1 ? Color.pink.opacity(0.2) : Color.secondary.opacity(0.15))
                        .foregroundColor(isV1 ? .pink : .secondary)
                        .cornerRadius(4)
                        
                        if isCurrentlyPlaying {
                            Text("NOW PLAYING")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.pink)
                                .foregroundColor(.white)
                                .cornerRadius(4)
                        }
                    }
                    
                    Text(version.name)
                        .font(.body.weight(isCurrentlyPlaying || isV1 ? .semibold : .medium))
                        .foregroundColor(isCurrentlyPlaying ? .pink : .primary)
                        .lineLimit(2)
                    
                    Text("BV: \(version.bvid) • UP: \(version.uploader)")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    
                    HStack(spacing: 8) {
                        Text(version.audioQuality)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.gray.opacity(0.15))
                            .cornerRadius(3)
                        
                        if version.duration > 0 {
                            Text(version.formattedDuration)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                
                Spacer()
                
                if editMode != .active {
                    // Direct Play Button
                    Button(action: {
                        commitMetadataDrafts()
                        playerManager.play(song: song, specificVersion: version, in: playlist)
                        dismiss()
                    }) {
                        Image(systemName: isCurrentlyPlaying && playerManager.isPlaying ? "speaker.wave.3.fill" : "play.circle")
                            .font(.title3)
                            .foregroundColor(.pink)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Play Version")
                    
                    // Enable / Disable toggle
                    Toggle("", isOn: versionBinding.isEnabled)
                        .labelsHidden()
                }
            }
            
            // Quick Edit & V1 Assignment Strip
            if editMode != .active {
                HStack(spacing: 10) {
                    Button(action: {
                        beginRename(version)
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "pencil")
                                .font(.caption2.weight(.semibold))
                            Text("Rename")
                                .font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.12))
                        .foregroundColor(.primary)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.borderless)
                    
                    if !isV1 {
                        Button(action: {
                            promoteToV1(version)
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "star.fill")
                                    .font(.caption2.weight(.semibold))
                                Text("Set as V1")
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.pink.opacity(0.15))
                            .foregroundColor(.pink)
                            .cornerRadius(6)
                        }
                        .buttonStyle(.borderless)
                    }
                    
                    Spacer()
                    
                    if song.versions.count > 1 {
                        Menu {
                            versionMenuItems(for: version, at: index, includePlay: false)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .padding(4)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !isV1 {
                Button {
                    promoteToV1(version)
                } label: {
                    Label("Set as V1", systemImage: "star.fill")
                }
                .tint(.pink)
            }
        }
        .contextMenu {
            versionMenuItems(for: version, at: index, includePlay: true)
        }
    }
    
    @ViewBuilder
    private func versionMenuItems(for version: SongVersion, at index: Int, includePlay: Bool) -> some View {
        let isV1 = (index == 0)
        
        Button(action: { beginRename(version) }) {
            Label("Rename Version", systemImage: "pencil")
        }
        
        if !isV1 {
            Button(action: { promoteToV1(version) }) {
                Label("Set as V1 (Primary)", systemImage: "star.fill")
            }
        }
        
        if song.versions.count > 1 {
            if index > 0 {
                Button(action: { moveVersion(at: index, by: -1) }) {
                    Label("Move Up", systemImage: "arrow.up")
                }
            }
            if index < song.versions.count - 1 {
                Button(action: { moveVersion(at: index, by: 1) }) {
                    Label("Move Down", systemImage: "arrow.down")
                }
            }
        }
        
        if includePlay {
            Button(action: {
                commitMetadataDrafts()
                playerManager.play(song: song, specificVersion: version, in: playlist)
                dismiss()
            }) {
                Label("Play This Version", systemImage: "play.fill")
            }
        }
        
        if song.versions.count > 1 {
            Divider()
            Button(role: .destructive, action: {
                deleteVersions(at: IndexSet(integer: index))
            }) {
                Label("Remove Version", systemImage: "trash")
            }
        }
    }
    
    // MARK: - Actions
    
    private func commitMetadataDrafts() {
        guard !wasMergedOut else { return }
        let trimmedTitle = songTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = songArtistDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        
        var didChange = false
        if !trimmedTitle.isEmpty && trimmedTitle != song.title {
            song.title = trimmedTitle
            didChange = true
        } else if trimmedTitle.isEmpty {
            songTitleDraft = song.title
        }
        
        if !trimmedArtist.isEmpty && trimmedArtist != song.artist {
            song.artist = trimmedArtist
            didChange = true
        } else if trimmedArtist.isEmpty {
            songArtistDraft = song.artist
        }
        
        if didChange {
            PlaylistStorageManager.shared.savePlaylists()
            playerManager.syncUpdatedSong(song, in: playlist.id)
        }
    }
    
    private func beginRename(_ version: SongVersion) {
        renameTargetVersionId = version.id
        versionRenameDraft = version.name
        showingRenameVersionAlert = true
    }
    
    private func applyVersionRename(id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        song.renameVersion(withId: id, to: trimmed)
        PlaylistStorageManager.shared.savePlaylists()
        playerManager.syncUpdatedSong(song, in: playlist.id)
        
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    
    private func promoteToV1(_ version: SongVersion) {
        withAnimation(.easeInOut(duration: 0.25)) {
            song.setPrimaryVersion(withId: version.id)
        }
        PlaylistStorageManager.shared.savePlaylists()
        playerManager.syncUpdatedSong(song, in: playlist.id)
        
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    
    private func moveVersion(at index: Int, by offset: Int) {
        let newIndex = index + offset
        guard song.versions.indices.contains(index),
              song.versions.indices.contains(newIndex) else {
            return
        }
        let destination = offset > 0 ? newIndex + 1 : newIndex
        moveVersions(from: IndexSet(integer: index), to: destination)
    }
    
    private func moveVersions(from source: IndexSet, to destination: Int) {
        let previousPrimaryPic = song.versions.first?.picUrl
        withAnimation(.easeInOut(duration: 0.2)) {
            song.versions.move(fromOffsets: source, toOffset: destination)
            song.syncPrimaryMetadataAfterReorder(previousPrimaryPic: previousPrimaryPic)
        }
        PlaylistStorageManager.shared.savePlaylists()
        playerManager.syncUpdatedSong(song, in: playlist.id)
    }
    
    private func deleteVersions(at indexSet: IndexSet) {
        guard song.versions.count > indexSet.count else { return }
        let previousPrimaryPic = song.versions.first?.picUrl
        withAnimation {
            song.versions.remove(atOffsets: indexSet)
            song.syncPrimaryMetadataAfterReorder(previousPrimaryPic: previousPrimaryPic)
        }
        PlaylistStorageManager.shared.savePlaylists()
        playerManager.syncUpdatedSong(song, in: playlist.id)
    }
    
    private func finishAndDismiss() {
        focusedField = nil
        commitMetadataDrafts()
        playerManager.syncUpdatedSong(song, in: playlist.id, switchToV1IfLocked: true)
        dismiss()
    }
    
    private func addVersionFromBili() {
        let input = newVersionBvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        
        isLoadingInfo = true
        errorMessage = nil
        
        Task {
            guard let parsed = await BilibiliURLParser.parseAsync(input: input) else {
                await MainActor.run {
                    self.isLoadingInfo = false
                    self.errorMessage = "Invalid BV ID, URL, or b23.tv link."
                }
                return
            }
            
            do {
                let details = try await BilibiliAPIService.shared.fetchVideoDetails(bvid: parsed.bvid, pageIndex: parsed.pageIndex)
                let label = newVersionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? details.title
                    : newVersionName.trimmingCharacters(in: .whitespacesAndNewlines)
                
                await MainActor.run {
                    if details.pages.count > 1 && parsed.pageIndex == 1 && !newVersionBvid.contains("p=") {
                        // Multi-part video: Import each part as a distinct version option
                        for page in details.pages {
                            let partTitle = page.part.isEmpty ? "Part \(page.page)" : page.part
                            let customPrefix = newVersionName.trimmingCharacters(in: .whitespacesAndNewlines)
                            let partLabel = customPrefix.isEmpty ? "\(details.title) (\(partTitle))" : "\(customPrefix) - \(partTitle)"
                            let version = SongVersion(
                                name: partLabel,
                                bvid: details.bvid,
                                cid: page.cid,
                                uploader: details.uploader,
                                duration: page.duration > 0 ? page.duration : details.duration,
                                audioQuality: "192kbps DASH",
                                picUrl: details.picUrl
                            )
                            song.versions.append(version)
                        }
                    } else {
                        let newVersion = SongVersion(
                            name: label,
                            bvid: details.bvid,
                            cid: details.cid,
                            uploader: details.uploader,
                            duration: details.duration,
                            audioQuality: "192kbps DASH",
                            picUrl: details.picUrl
                        )
                        song.versions.append(newVersion)
                    }
                    PlaylistStorageManager.shared.savePlaylists()
                    playerManager.syncUpdatedSong(song, in: playlist.id)
                    newVersionBvid = ""
                    newVersionName = ""
                    isLoadingInfo = false
                }
            } catch {
                await MainActor.run {
                    isLoadingInfo = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
