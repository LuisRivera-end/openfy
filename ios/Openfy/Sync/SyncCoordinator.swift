import Combine
import Foundation
import SwiftUI

/// High-level LAN sync state surfaced to SwiftUI views.
enum SyncStatus: Equatable, Sendable {
    case unlinked
    case searching
    case pairing
    case linked(pcName: String)
    case syncing(pcName: String)
}

/// Main-actor coordinator connecting `SQLiteSyncStore`, `SyncClient`, `LanDiscovery`,
/// `SyncEvents`, and `LibraryRepository` with debounced triggers and single-flight exchanges.
@MainActor
final class SyncCoordinator: ObservableObject {
    @Published private(set) var status: SyncStatus = .unlinked
    @Published private(set) var link: SyncLink?
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var isLiveConnected: Bool = false
    @Published private(set) var librarySyncEnabled: Bool = true
    @Published private(set) var telemetryEnabled: Bool = false
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var lastError: String?

    @Published private(set) var discoveredPCs: [DiscoveredPC] = []
    @Published private(set) var isDiscovering: Bool = false
    @Published private(set) var localNetworkDenied: Bool = false
    @Published private(set) var localNetworkPermissionMessage: String?

    var isLinked: Bool {
        link != nil
    }

    var linkedPCName: String {
        guard let link else { return "" }
        let trimmed = link.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? link.host : trimmed
    }

    var statusSummary: String {
        switch status {
        case .unlinked:
            return "Sin vincular"
        case .searching:
            return "Buscando tu PC…"
        case .pairing:
            return "Vinculando…"
        case .syncing:
            return "Sincronizando…"
        case .linked:
            if isLiveConnected {
                return "Conectado en vivo"
            }
            if lastError != nil {
                return "Sin conexión con tu PC"
            }
            return lastSyncDate != nil ? "Al día" : "Vinculado"
        }
    }

    private let store: SQLiteSyncStore
    private let client: SyncClient
    private let discovery: LanDiscovery
    private let events: SyncEvents

    private var cancellables: Set<AnyCancellable> = []
    private var isAppActive = true
    private var wantsDiscovery = false
    private var probeTask: Task<Void, Never>?
    private var sseTask: Task<Void, Never>?
    private var remoteDebounceTask: Task<Void, Never>?
    private var activeSyncTask: Task<Void, Never>?
    private var pendingFollowUpSync = false

    init(
        store: SQLiteSyncStore,
        client: SyncClient,
        discovery: LanDiscovery,
        library: LibraryRepository,
        events: SyncEvents = SyncEvents()
    ) {
        self.store = store
        self.client = client
        self.discovery = discovery
        self.events = events

        discovery.$services
            .receive(on: RunLoop.main)
            .assign(to: &$discoveredPCs)

        discovery.$isSearching
            .receive(on: RunLoop.main)
            .sink { [weak self] searching in
                guard let self else { return }
                self.isDiscovering = searching
                if !self.isLinked && self.status != .pairing {
                    self.status = searching ? .searching : .unlinked
                }
            }
            .store(in: &cancellables)

        discovery.$localNetworkDenied
            .receive(on: RunLoop.main)
            .assign(to: &$localNetworkDenied)

        discovery.$permissionMessage
            .receive(on: RunLoop.main)
            .assign(to: &$localNetworkPermissionMessage)

        discovery.onServiceResolved = { [weak self] pc in
            Task { @MainActor [weak self] in
                await self?.handleDiscoveredPC(pc)
            }
        }

        // Debounce local library outbox changes by ~2 seconds before exchanging.
        library.localChanges
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isLinked, self.librarySyncEnabled else { return }
                Task { @MainActor [weak self] in
                    await self?.syncNow()
                }
            }
            .store(in: &cancellables)

        // Debounce local listening session flushes separately so exchanges only run when telemetry sharing is on.
        library.sessionChanges
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isLinked, self.telemetryEnabled else { return }
                Task { @MainActor [weak self] in
                    await self?.syncNow()
                }
            }
            .store(in: &cancellables)

        Task { @MainActor [weak self] in
            await self?.loadInitialState()
        }
    }

    // MARK: - Discovery & Lifecycle

    func startDiscovery() {
        wantsDiscovery = true
        probeTask?.cancel()
        probeTask = nil
        discovery.start()
        if !isLinked && status != .pairing {
            status = .searching
        }
    }

    func stopDiscovery() {
        wantsDiscovery = false
        if probeTask == nil {
            discovery.stop()
        }
        if !isLinked && status == .searching {
            status = .unlinked
        }
    }

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isAppActive = true
            if isLinked {
                restartEventStream()
                probeDiscovery()
                Task { @MainActor [weak self] in
                    await self?.syncNow()
                }
            } else if wantsDiscovery && !discovery.isSearching {
                discovery.start()
                if status != .pairing {
                    status = .searching
                }
            }
        case .inactive:
            // Keep Bonjour discovery alive across system permission prompts (Local Network, Camera).
            break
        case .background:
            isAppActive = false
            probeTask?.cancel()
            probeTask = nil
            stopEventStream()
            discovery.stop()
        @unknown default:
            break
        }
    }

    func clearError() {
        lastError = nil
    }

    // MARK: - Pairing

    @discardableResult
    func pair(payload: PairingPayload) async -> Bool {
        await performPairing {
            try await self.client.pair(payload: payload)
        }
    }

    @discardableResult
    func pair(service: DiscoveredPC, code: String) async -> Bool {
        await performPairing {
            try await self.client.pair(
                host: service.host,
                port: service.port,
                code: code,
                expectedServiceId: service.serviceId,
                expectedName: service.name
            )
        }
    }

    @discardableResult
    func pair(address: String, code: String) async -> Bool {
        await performPairing {
            try await self.client.pairManual(address: address, code: code)
        }
    }

    // MARK: - Sync & Preferences

    func syncNow() async {
        guard isLinked else { return }

        if let existing = activeSyncTask {
            pendingFollowUpSync = true
            await existing.value
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runSyncLoop()
        }
        activeSyncTask = task
        await task.value
    }

    func setLibrarySyncEnabled(_ enabled: Bool) async {
        guard isLinked else { return }
        if let updated = await store.setLibrarySyncEnabled(enabled) {
            link = updated
            librarySyncEnabled = updated.syncLibrary
            telemetryEnabled = updated.syncTelemetry
        } else {
            librarySyncEnabled = enabled
        }
        await syncNow()
    }

    func setTelemetryEnabled(_ enabled: Bool) async {
        guard isLinked else { return }
        if let updated = await store.setTelemetryEnabled(enabled) {
            link = updated
            librarySyncEnabled = updated.syncLibrary
            telemetryEnabled = updated.syncTelemetry
        } else {
            telemetryEnabled = enabled
        }
        await syncNow()
    }

    func unpair() async {
        pendingFollowUpSync = false
        remoteDebounceTask?.cancel()
        remoteDebounceTask = nil
        probeTask?.cancel()
        probeTask = nil
        if !wantsDiscovery {
            discovery.stop()
        }
        stopEventStream()
        let runningSync = activeSyncTask
        activeSyncTask = nil
        runningSync?.cancel()

        await client.unlink()
        await runningSync?.value

        link = nil
        isSyncing = false
        isLiveConnected = false
        librarySyncEnabled = true
        telemetryEnabled = false
        lastSyncDate = nil
        lastError = nil
        status = isDiscovering ? .searching : .unlinked
    }

    // MARK: - Private

    private func loadInitialState() async {
        let saved = await store.link()
        link = saved
        librarySyncEnabled = saved?.syncLibrary ?? true
        telemetryEnabled = saved?.syncTelemetry ?? false
        if saved != nil {
            status = .linked(pcName: linkedPCName)
            if isAppActive {
                restartEventStream()
                probeDiscovery()
                await syncNow()
            }
        } else {
            status = isDiscovering ? .searching : .unlinked
        }
    }

    private func performPairing(_ work: @escaping () async throws -> SyncLink) async -> Bool {
        lastError = nil
        status = .pairing
        do {
            let created = try await work()
            link = created
            librarySyncEnabled = created.syncLibrary
            telemetryEnabled = created.syncTelemetry
            status = .linked(pcName: linkedPCName)
            wantsDiscovery = false
            probeTask?.cancel()
            probeTask = nil
            discovery.stop()
            if isAppActive {
                restartEventStream()
            }
            await syncNow()
            return true
        } catch is CancellationError {
            status = isLinked ? .linked(pcName: linkedPCName) : (isDiscovering ? .searching : .unlinked)
            return false
        } catch {
            lastError = Self.spanishErrorMessage(for: error)
            status = isLinked ? .linked(pcName: linkedPCName) : (isDiscovering ? .searching : .unlinked)
            return false
        }
    }

    private func runSyncLoop() async {
        defer {
            activeSyncTask = nil
            isSyncing = false
            if isLinked {
                status = .linked(pcName: linkedPCName)
            } else {
                status = isDiscovering ? .searching : .unlinked
            }
        }

        repeat {
            pendingFollowUpSync = false
            guard isLinked, !Task.isCancelled else { break }

            isSyncing = true
            status = .syncing(pcName: linkedPCName)

            do {
                let result = try await client.syncNow()
                guard !Task.isCancelled, isLinked else { break }
                link = result.link
                librarySyncEnabled = result.link.syncLibrary
                telemetryEnabled = result.link.syncTelemetry
                lastSyncDate = Date()
                lastError = nil
            } catch is CancellationError {
                break
            } catch {
                guard !Task.isCancelled, isLinked else { break }
                lastError = Self.spanishErrorMessage(for: error)
                if let syncError = error as? SyncClientError {
                    if syncError == .unauthorized || syncError == .pinMismatch {
                        isLiveConnected = false
                    } else if syncError == .unreachable, isAppActive {
                        probeDiscovery()
                    }
                } else if isAppActive {
                    probeDiscovery()
                }
                break
            }
        } while pendingFollowUpSync && isLinked && !Task.isCancelled
    }

    private func probeDiscovery(durationSeconds: TimeInterval = 15) {
        guard isLinked, isAppActive else { return }
        probeTask?.cancel()
        if !discovery.isSearching {
            discovery.start()
        }
        probeTask = Task { @MainActor [weak self] in
            let nanos = UInt64(max(1, durationSeconds) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard let self, !Task.isCancelled else { return }
            self.probeTask = nil
            if !self.wantsDiscovery {
                self.discovery.stop()
            }
        }
    }

    private func handleDiscoveredPC(_ pc: DiscoveredPC) async {
        guard isLinked else { return }
        let updated = await client.updateEndpointIfPinned(pc)
        if updated {
            if probeTask != nil && !wantsDiscovery {
                probeTask?.cancel()
                probeTask = nil
                discovery.stop()
            }
            link = await store.link()
            librarySyncEnabled = link?.syncLibrary ?? true
            telemetryEnabled = link?.syncTelemetry ?? false
            if isLinked {
                status = isSyncing ? .syncing(pcName: linkedPCName) : .linked(pcName: linkedPCName)
                if isAppActive {
                    restartEventStream()
                }
                await syncNow()
            }
        }
    }

    private func restartEventStream() {
        stopEventStream()
        guard isAppActive, let current = link else { return }
        let stream = events.stream(
            host: current.host,
            port: current.port,
            pin: current.pin,
            token: current.token
        )
        sseTask = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self, !Task.isCancelled else { break }
                self.handleSyncEvent(event)
            }
        }
    }

    private func stopEventStream() {
        sseTask?.cancel()
        sseTask = nil
        remoteDebounceTask?.cancel()
        remoteDebounceTask = nil
        isLiveConnected = false
    }

    private func handleSyncEvent(_ event: SyncEvent) {
        switch event {
        case .connected(let connected):
            isLiveConnected = connected
            if connected {
                lastError = nil
            }
        case .syncAvailable:
            remoteDebounceTask?.cancel()
            remoteDebounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.isLinked, self.isAppActive else { return }
                await self.syncNow()
            }
        case .unauthorized:
            isLiveConnected = false
            lastError = SyncClientError.unauthorized.errorDescription
        case .pinMismatch:
            isLiveConnected = false
            lastError = SyncClientError.pinMismatch.errorDescription
        }
    }

    private static func spanishErrorMessage(for error: Error) -> String {
        if let syncError = error as? SyncClientError, let description = syncError.errorDescription {
            return description
        }
        return SyncClientError.unreachable.errorDescription
            ?? "No se pudo conectar con tu PC. Comprueba que estén en la misma red Wi-Fi."
    }
}
