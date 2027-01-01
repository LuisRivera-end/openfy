import Foundation

/// The phone owns the selection and walks its catalog one item at a time. Only the current
/// item is retained here. Its offset in the announcement is the final byte count.
struct MacFirstCopy {
    struct Item: Sendable {
        let hash: String
        let track: Track
        let size: Int64
        let index: Int
        let count: Int
        var part: ImportPart { track.isLocal ? .localFiles : .downloads }

        init(_ body: LinkBody) throws {
            guard let hash = body.hash, LinkLimits.hash(hash), let size = body.offset,
                  size > 0, SyncValidation.safe.contains(size), let index = body.index, let count = body.total,
                  (0..<1_000_000).contains(index), count > index, count <= 1_000_000,
                  let entries = body.entries, entries.count == 1, let entry = entries.first,
                  entry.hash == hash, SyncValidation.text(entry.title), entry.artist.utf16.count <= 1000,
                  (entry.album?.utf16.count ?? 0) <= 1000, SyncValidation.artwork(entry.artwork)
            else { throw LinkFailure.invalid }
            let local = entry.id == "portable:" + hash
            let video = local ? "" : String(entry.id.dropFirst(8))
            guard local || (entry.id == "youtube:" + video && ListeningEntryCodec.isValidYouTubeVideoId(video))
            else { throw LinkFailure.invalid }
            self.hash = hash
            self.size = size
            self.index = index
            self.count = count
            track = Track(videoId: video, title: entry.title, artists: entry.artist.isEmpty ? [] : [entry.artist],
                album: entry.album, artwork: entry.artwork, duration: nil, songId: entry.id, source: local ? "local" : "youtube")
        }
    }

    var device: String?
    var selected: Set<ImportPart>?
    var item: Item?
    var progress: TransferProgress?
    var timeout: Task<Void, Never>?
    var generation = UUID()

    static func request(_ parts: Set<ImportPart>) -> LinkEnvelope {
        .init(type: .libraryChanged, body: .init(capabilities: ImportPart.allCases.filter(parts.contains).map(\.rawValue)))
    }

    static func validateSettings(_ body: LinkBody) throws {
        if let theme = body.theme {
            guard let style = theme["style"], ThemeStyle(rawValue: style) != nil,
                  let mode = theme["mode"], ThemeMode(rawValue: mode) != nil,
                  let colors = theme["colors"], colors.utf8.count <= LinkLimits.headers else { throw LinkFailure.invalid }
        }
        if let gains = body.equalizer {
            guard gains.count == 10, gains.allSatisfy({ $0.isFinite && (-12...12).contains($0) })
            else { throw LinkFailure.invalid }
        }
    }

    static func colors(_ body: LinkBody) async throws -> [ThemeStyle: ColorSelection] {
        try validateSettings(body)
        return ThemeStore.parseThemeColorsJSON(body.theme?["colors"])
    }
}

extension MacLinkDriver {
    func startImport(_ parts: Set<ImportPart>) async {
        let phones = peers.values.filter { $0.value.canControl }
        guard phones.count == 1, let peer = phones.first else { onEvent?(.failure(.unavailable)); return }
        await startImport(parts, from: peer.value)
    }

    func startImport(_ parts: Set<ImportPart>, from phone: LinkPeer) async {
        guard active, let part = ImportPart.allCases.first(where: parts.contains) else { return }
        guard let peer = peers[phone.id], peer.value.canControl, let channel = peer.channel,
              copy.device == nil || copy.device == peer.value.id else { onEvent?(.failure(.unavailable)); return }
        if copy.device != nil { resumeCopy(peer.value.id); return }
        copy = MacFirstCopy(device: peer.value.id, selected: parts, progress: .init(part: part))
        onEvent?(.transfer(copy.progress))
        channel.enqueue(MacFirstCopy.request(parts))
        waitForCopy()
    }

    private func waitForCopy() {
        copy.timeout?.cancel()
        let key = copy.generation
        copy.timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard self?.copy.generation == key else { return }
            self?.pauseCopy()
            self?.onEvent?(.failure(.suspended))
        }
    }

    private func endCopy() {
        copy.timeout?.cancel()
        copy = MacFirstCopy()
        onEvent?(.transfer(nil))
    }

    func cancelImport() {
        guard let id = copy.device else { return }
        if let hash = copy.item?.hash {
            peers[id]?.channel?.enqueue(.init(type: .fileCancel, body: .init(hash: hash)))
            action { [inbox] in await inbox?.cancel(id, hash: hash, discard: true) }
        }
        peers[id]?.channel?.enqueue(MacFirstCopy.request([]))
        endCopy()
    }

    func pauseCopy() {
        copy.timeout?.cancel()
        copy.timeout = nil
        guard copy.device != nil else { return }
        copy.progress?.paused = true
        onEvent?(.transfer(copy.progress))
    }

    func resumeCopy(_ id: String) {
        guard copy.device == id, let channel = peers[id]?.channel else { return }
        if let item = copy.item {
            let generation = copy.generation
            action { [weak self] in await self?.fetch(item, from: id, generation: generation) }
        } else if let parts = copy.selected {
            channel.enqueue(MacFirstCopy.request(parts))
            waitForCopy()
        }
    }

    func importMessage(_ message: LinkEnvelope, from id: String) async {
        let body = message.body
        guard copy.device == nil || copy.device == id else { return }
        do {
            if message.type == .settingsSnapshot {
                let key = copy.generation
                let channel = peers[id]?.channel
                let colors = try await MacFirstCopy.colors(body)
                guard active, copy.generation == key, let channel, peers[id]?.channel === channel else { return }
                applySettings(body, colors: colors, from: id)
                if let parts = copy.selected, parts.isDisjoint(with: [.downloads, .localFiles]) { endCopy() }
                return
            }
            // An empty library.changed merely reports an edit. The phone drives exchange.
            guard body.hash != nil else {
                if body.total == 0, copy.device == id { endCopy() }
                return
            }
            let item = try MacFirstCopy.Item(body)
            guard peers[id]?.value.capabilities.contains("localTracks") == true,
                  copy.selected?.contains(item.part) != false else { throw LinkFailure.invalid }
            // The phone starts over when it lost its plan, for instance because iOS closed it.
            if let previous = copy.item, previous.hash != item.hash, item.index > 0 {
                guard previous.index + 1 == item.index, copy.progress?.completed == item.index else {
                    throw LinkFailure.invalid
                }
            }
            copy.device = id
            copy.item = item
            copy.generation = UUID()
            copy.progress = .init(part: item.part, completed: item.index, total: item.count)
            await fetch(item, from: id, generation: copy.generation)
        } catch { onEvent?(.failure(.invalid)) }
    }

    private func applySettings(_ body: LinkBody, colors: [ThemeStyle: ColorSelection], from id: String) {
        let defaults = services.preferencesDefaults
        let key = "link.initialSettings." + id
        if let theme = body.theme, copy.selected?.contains(.theme) != false,
           !defaults.bool(forKey: key + ".theme"),
           let style = theme["style"].flatMap(ThemeStyle.init(rawValue:)),
           let mode = theme["mode"].flatMap(ThemeMode.init(rawValue:)) {
            let store = services.themeStore
            store.select(style: style)
            store.select(mode: mode)
            for (target, selection) in colors {
                switch selection {
                case .preset(let value): store.select(preset: value, for: target)
                case .custom(let hex): store.select(custom: hex, for: target)
                }
            }
            defaults.set(true, forKey: key + ".theme")
        }
        if let gains = body.equalizer, copy.selected?.contains(.equalizer) != false,
           !defaults.bool(forKey: key + ".equalizer") {
            for (index, value) in gains.enumerated() { EqualizerSettings.shared.setBand(index, db: value) }
            defaults.set(true, forKey: key + ".equalizer")
        }
    }

    private func fetch(_ item: MacFirstCopy.Item, from id: String, generation: UUID) async {
        guard let inbox, let socket = peers[id]?.channel, copy.generation == generation else { return }
        do {
            let offset: Int64
            let source = try await inbox.source(item.hash)
            if let existing = source {
                guard existing.size == item.size else { throw LinkFailure.invalid }
                offset = item.size
            } else {
                offset = try await inbox.request(item.hash, from: id, track: item.track, size: item.size)
            }
            guard active, peers[id]?.channel === socket, copy.generation == generation else { return }
            socket.enqueue(.init(type: .fileRequest, body: .init(hash: item.hash, offset: offset)))
            await copyProgress(id, hash: item.hash, bytes: offset, total: item.size)
        } catch {
            guard copy.generation == generation else { return }
            fileFailed(item.hash, from: id)
        }
    }

    func copyProgress(_ id: String, hash: String, bytes: Int64, total: Int64) async {
        guard copy.device == id, let item = copy.item, item.hash == hash,
              total == item.size, (0...total).contains(bytes) else { return }
        let completed = item.index + (bytes == total ? 1 : 0)
        // A multi-file announcement gives only the current size. Use counts for overall progress.
        copy.progress = .init(part: item.part, completed: completed, total: item.count,
                              bytes: bytes, totalBytes: item.count == 1 ? total : 0, paused: !active)
        onEvent?(.transfer(copy.progress))
        if completed == item.count { endCopy() }
        else if active { waitForCopy() }
    }

    func fileFailed(_ hash: String, from id: String) {
        if copy.device == id, copy.item?.hash == hash { pauseCopy() }
        onEvent?(.failure(.fileOnOtherDevice))
    }
}
