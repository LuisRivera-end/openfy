import CarPlay
import Combine
import Observation
import UIKit

/// The car is a second controller for the phone's player, never a second audio session.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPNowPlayingTemplateObserver {
    private var controller: CPInterfaceController?
    private var changes: AnyCancellable?
    private var selection: Task<Void, Never>?
    private var playback: PlaybackController { AppServices.shared.playback }
    private var library: LibraryRepository { AppServices.shared.library }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect controller: CPInterfaceController) {
        self.controller = controller
        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.add(self)
        nowPlaying.upNextTitle = String(localized: "Cola")
        configureControls()
        controller.setRootTemplate(list(.home, title: "Openfy"), animated: false, completion: nil)

        // Coalesce the multiple publications of a single queue replacement or library transaction.
        changes = Publishers.MergeMany([
            library.$songsById.map { _ in () }.eraseToAnyPublisher(),
            library.$playlists.map { _ in () }.eraseToAnyPublisher(),
            playback.$queue.map { _ in () }.eraseToAnyPublisher(),
            playback.$index.map { _ in () }.eraseToAnyPublisher(),
            playback.$shuffleMode.map { _ in () }.eraseToAnyPublisher(),
            playback.$repeatMode.map { _ in () }.eraseToAnyPublisher()
        ]).debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
        observeTransport()
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController controller: CPInterfaceController) {
        guard self.controller === controller else { return }
        changes = nil
        selection?.cancel()
        selection = nil
        CPNowPlayingTemplate.shared.remove(self)
        self.controller = nil
        playback.save(force: true)
    }

    private func observeTransport() {
        // Status is observable independently of the playhead and the Combine queue.
        withObservationTracking {
            _ = playback.status
        } onChange: { [weak self, weak controller] in
            Task { @MainActor in
                guard let self, let controller, self.controller === controller else { return }
                self.observeTransport()
                self.refresh()
                if case .failed(let message) = self.playback.status { self.alert(message) }
            }
        }
    }

    private func refresh() {
        guard let controller else { return }
        configureControls()
        for case let template as CPListTemplate in controller.templates {
            if let page = template.userInfo as? Page { update(template, page: page) }
        }
    }

    private func configureControls() {
        let template = CPNowPlayingTemplate.shared
        template.isUpNextButtonEnabled = playback.index + 1 < playback.queue.count
        guard let track = playback.current else {
            template.updateNowPlayingButtons([])
            return
        }
        let favorite = library.isFavorite(track.songId)
        let shuffle = playback.shuffleMode
        let repeatMode = playback.repeatMode
        func button(_ symbol: String, label: String, selected: Bool,
                    action: @escaping (CarPlaySceneDelegate) -> Void) -> CPNowPlayingButton {
            let image = UIImage(systemName: symbol) ?? UIImage()
            image.accessibilityLabel = label
            let button = CPNowPlayingImageButton(image: image) { [weak self] _ in
                if let self { action(self) }
            }
            button.isSelected = selected
            return button
        }
        template.updateNowPlayingButtons([
            button(favorite ? "heart.fill" : "heart",
                   label: favorite ? String(localized: "Quitar de favoritas") : String(localized: "Añadir a favoritas"),
                   selected: favorite) { scene in
                guard let current = scene.playback.current else { return }
                do {
                    try scene.library.setRemoteFavorite(!scene.library.isFavorite(current.songId), for: current)
                } catch { scene.alert(String(localized: "No se pudieron actualizar las favoritas.")) }
            },
            button(shuffle == .smart ? "sparkles" : "shuffle", label: String(localized: "Aleatorio"),
                   selected: shuffle != .off) { $0.playback.cycleShuffleMode() },
            button(repeatMode == .one ? "repeat.1" : "repeat", label: String(localized: "Repetir"),
                   selected: repeatMode != .off) { $0.playback.cycleRepeatMode() }
        ])
    }

    nonisolated func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        Task { @MainActor [weak self] in
            guard let self, let controller = self.controller else { return }
            let queue = self.list(.upcoming, title: String(localized: "A continuación"))
            controller.pushTemplate(queue, animated: true, completion: nil)
        }
    }

    private final class Page {
        let screen: CarPlayList
        var offset = 0
        init(_ screen: CarPlayList) { self.screen = screen }
    }

    private func list(_ screen: CarPlayList, title: String) -> CPListTemplate {
        let template = CPListTemplate(title: title, sections: [])
        let page = Page(screen)
        template.userInfo = page
        template.emptyViewTitleVariants = [screen == .playlists ? String(localized: "No hay listas") : String(localized: "No hay canciones")]
        template.emptyViewSubtitleVariants = [screen == .upcoming ? String(localized: "Fin de la cola") : String(localized: "Añade música en el iPhone.")]
        update(template, page: page)
        return template
    }

    private func item(_ title: String, detail: String? = nil, symbol: String? = nil,
                      action: @escaping (CarPlaySceneDelegate) -> Void) -> CPListItem {
        let item = CPListItem(text: title, detailText: detail, image: symbol.flatMap { UIImage(systemName: $0) })
        item.handler = { [weak self] _, complete in
            if let self, self.controller != nil { action(self) }
            complete()
        }
        return item
    }

    private func folder(_ screen: CarPlayList, _ title: String, _ symbol: String) -> CPListItem {
        let row = item(title, symbol: symbol) { scene in
            scene.controller?.pushTemplate(scene.list(screen, title: title), animated: true, completion: nil)
        }
        row.accessoryType = .disclosureIndicator
        return row
    }

    private func home() -> [CPListItem] {
        var rows = [CPListItem]()
        if let track = playback.current {
            let row = item(track.title, detail: track.artistLine, symbol: "play.circle.fill") { scene in
                if !scene.playback.isPlaying { scene.playback.play() }
                scene.showPlayer()
            }
            row.isPlaying = playback.isPlaying
            rows.append(row)
        }
        rows += [
            folder(.favorites, String(localized: "Favoritas"), "heart.fill"),
            folder(.playlists, String(localized: "Listas"), "music.note.list"),
            folder(.offline, String(localized: "Sin conexión"), "arrow.down.circle.fill"),
            folder(.songs, String(localized: "Canciones"), "music.note")
        ]
        return rows
    }

    private func update(_ template: CPListTemplate, page: Page) {
        let limit = min(100, max(1, CPListTemplate.maximumItemCount))
        func pageButton(_ title: String, _ offset: Int) -> CPListItem {
            item(title) { [weak template] scene in
                guard let template else { return }
                page.offset = offset
                scene.update(template, page: page)
            }
        }
        func rows(_ count: Int, makeItem: (Int) -> CPListItem) -> [CPListItem] {
            let slice = CarPlayPage(count: count, offset: page.offset, limit: limit)
            page.offset = slice.range.lowerBound
            var result = slice.range.map(makeItem)
            if let previous = slice.previous { result.insert(pageButton(String(localized: "Anteriores"), previous), at: 0) }
            if let next = slice.next { result.append(pageButton(String(localized: "Siguientes"), next)) }
            return result
        }

        let items: [CPListItem]
        switch page.screen {
        case .home:
            let menu = home()
            items = rows(menu.count) { menu[$0] }
        case .playlists:
            let lists = library.playlists
            items = rows(lists.count) { index in
                let playlist = lists[index]
                return folder(.playlist(playlist.id), playlist.name, "music.note.list")
            }
        case .upcoming:
            let queue = playback.upcoming
            items = rows(queue.count) { index in
                let entry = queue[index]
                return item(entry.track.title, detail: entry.track.artistLine) { scene in
                    scene.playback.jump(toEntry: entry.id)
                    scene.controller?.popTemplate(animated: true, completion: nil)
                }
            }
        default:
            let songs = page.screen.songs(in: library.songs, byID: library.songsById, playlists: library.playlists)
            let title = template.title
            let origin = page.screen.origin(playlists: library.playlists)
            items = rows(songs.count) { index in
                let song = songs[index]
                let row = item(song.title, detail: song.artist) { scene in
                    scene.play(songs, at: index, context: title, origin: origin)
                }
                row.isPlaying = playback.isPlaying(songId: song.id)
                return row
            }
        }
        template.updateSections(items.isEmpty ? [] : [CPListSection(items: items)])
    }

    private func play(_ songs: [SongRecord], at index: Int, context: String?, origin: RecentContext?) {
        selection?.cancel()
        selection = Task { [weak self] in
            let queue = await Task.detached(priority: .userInitiated) {
                CarPlayList.queue(songs, selected: index)
            }.value
            guard !Task.isCancelled, let self, self.controller != nil else { return }
            guard let queue else { return self.alert(String(localized: "La canción ya no está disponible.")) }
            self.playback.play(queue.tracks, startAt: queue.index, context: context, origin: origin)
            self.showPlayer()
        }
    }

    private func showPlayer() {
        guard let controller, controller.topTemplate !== CPNowPlayingTemplate.shared else { return }
        configureControls()
        controller.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
    }

    private func alert(_ message: String) {
        guard let controller, controller.presentedTemplate == nil else { return }
        let dismiss = CPAlertAction(title: String(localized: "Aceptar"), style: .default) { [weak controller] _ in
            controller?.dismissTemplate(animated: true, completion: nil)
        }
        controller.presentTemplate(CPAlertTemplate(titleVariants: [message], actions: [dismiss]), animated: true, completion: nil)
    }
}
