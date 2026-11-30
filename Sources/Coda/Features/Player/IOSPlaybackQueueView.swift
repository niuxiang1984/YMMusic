import SwiftUI

/// The iPad queue shares the player's backdrop and replaces its lyric column.
/// There is no navigation container, sheet chrome, or separate background.
struct IOSInlinePlaybackQueueView: View {
    @EnvironmentObject private var player: PlayerService
    @Environment(\.nowPlayingFlushPanelEdges) private var flushPanelEdges
    @State private var rows: [InlineQueueItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            HStack(alignment: .center, spacing: Theme.Spacing.small) {
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text("播放队列")
                        .font(Theme.Typography.sectionTitle.weight(.bold))
                    Text("\(totalCount) 首歌曲")
                        .font(Theme.Typography.secondary.weight(.medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, flushPanelEdges ? 0 : Theme.Spacing.small)

            List {
                if !playedTracks.isEmpty {
                    queueSectionLabel("已播放")
                    ForEach(Array(playedTracks.enumerated()), id: \.offset) { _, track in
                        historyRow(track)
                            .listRowInsets(EdgeInsets(top: 7, leading: flushPanelEdges ? 0 : 8, bottom: 7, trailing: flushPanelEdges ? 0 : 8))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                }
                if let current = player.currentTrack {
                    queueSectionLabel("正在播放")
                    currentRow(current)
                        .listRowInsets(EdgeInsets(top: 7, leading: flushPanelEdges ? 0 : 8, bottom: 7, trailing: flushPanelEdges ? 0 : 8))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                if !rows.isEmpty {
                    queueSectionLabel("即将播放")
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                    inlineRow(item.track, upcomingIndex: index)
                        .listRowInsets(EdgeInsets(top: 7, leading: flushPanelEdges ? 0 : 8, bottom: 7, trailing: flushPanelEdges ? 0 : 8))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .onMove { offsets, destination in
                    if player.moveUpcoming(from: offsets, to: destination, matching: rows.map { $0.track.id }) {
                        rows.move(fromOffsets: offsets, toOffset: destination)
                    } else {
                        reconcile(player.upcomingTracks)
                    }
                }
                if rows.isEmpty && playedTracks.isEmpty && player.currentTrack == nil {
                    Text("播放队列是空的")
                        .font(Theme.Typography.body)
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity, minHeight: 140)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                PlaybackHandoffList()
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            #if os(iOS)
            .environment(\.editMode, .constant(.active))
            #endif
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.025),
                    .init(color: .black, location: 0.91),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, flushPanelEdges ? 0 : Theme.Layout.trackListInset)
        .padding(.top, flushPanelEdges ? 0 : Theme.Spacing.component)
        .accessibilityIdentifier("inlinePlaybackQueue")
        .onAppear { reconcile(player.upcomingTracks) }
        .onChange(of: player.upcomingTracks) { reconcile($0) }
    }

    private var playedTracks: [Track] {
        guard player.currentIndex > 0 else { return [] }
        return Array(player.activeQueue.prefix(player.currentIndex))
    }

    private var totalCount: Int {
        playedTracks.count + (player.currentTrack == nil ? 0 : 1) + player.upcomingTracks.count
    }

    private func queueSectionLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.secondary.weight(.semibold))
            .foregroundStyle(.white.opacity(0.55))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private func historyRow(_ track: Track) -> some View {
        Button {
            player.jumpTo(track)
        } label: {
            HStack(spacing: Theme.Spacing.control) {
                CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(144), animated: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(track.name)
                        .font(Theme.Typography.body.weight(.medium))
                        .foregroundStyle(.white.opacity(0.55))
                    Text(track.artistNames)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.white.opacity(0.4))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func currentRow(_ track: Track) -> some View {
        HStack(spacing: Theme.Spacing.control) {
            CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(144), animated: false)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text(track.name)
                    .font(Theme.Typography.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                Text(track.artistNames)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            PlayingIndicator(animating: player.isPlaying)
        }
        .contentShape(Rectangle())
    }

    /// Keep a distinct identity per occurrence, including duplicate songs,
    /// so native drag reordering moves the same row throughout the gesture.
    private func reconcile(_ tracks: [Track]) {
        var available = Dictionary(grouping: rows, by: { $0.track.id })
        rows = tracks.map { track in
            if var matches = available[track.id], !matches.isEmpty {
                var item = matches.removeFirst()
                available[track.id] = matches
                item.track = track
                return item
            }
            return InlineQueueItem(track: track)
        }
    }

    private func inlineRow(_ track: Track, upcomingIndex: Int) -> some View {
        Button {
            player.jumpToUpcoming(at: upcomingIndex, matching: track.id)
        } label: {
            HStack(spacing: Theme.Spacing.control) {
                CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(144), animated: false)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text(track.name)
                        .font(Theme.Typography.body.weight(.medium))
                        .foregroundStyle(.white.opacity(0.95))
                    Text(track.artistNames)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.white.opacity(0.55))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                player.removeUpcoming(at: upcomingIndex, matching: track.id)
            } label: {
                Label("从待播清单移除", systemImage: "minus.circle")
            }
        }
        .accessibilityAction(named: Text("上移")) {
            if upcomingIndex > 0 {
                moveRow(at: upcomingIndex, to: upcomingIndex - 1)
            }
        }
        .accessibilityAction(named: Text("下移")) {
            if upcomingIndex + 1 < rows.count {
                moveRow(at: upcomingIndex, to: upcomingIndex + 2)
            }
        }
    }

    private func moveRow(at index: Int, to destination: Int) {
        let offsets = IndexSet(integer: index)
        if player.moveUpcoming(from: offsets, to: destination, matching: rows.map { $0.track.id }) {
            withAnimation(.easeInOut(duration: 0.2)) {
                rows.move(fromOffsets: offsets, toOffset: destination)
            }
        }
    }
}

private struct InlineQueueItem: Identifiable {
    let id = UUID()
    var track: Track
}
