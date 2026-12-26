import Foundation

/// Full scoped requirements. The v1 client and its single-link doubles keep their original entry points.
protocol LinkedSyncStore: SyncStore {
    func links() async -> [SyncLink]
    func link(_ serviceId: String) async -> SyncLink?
    func saveLink(_ link: SyncLink) async
    func removeLink(_ serviceId: String) async
    func commitExchangeLink(expectedDeviceId: String, cursor: Int64, telemetryCursor: Int64,
                            incomingPreferences: SyncPreferences?, for serviceId: String) async -> SyncLink?
    func updateLinkEndpoint(expectedDeviceId: String, host: String?, port: Int?, name: String?, for serviceId: String) async -> SyncLink?
    func telemetryEnabled(for serviceId: String) async -> Bool
    func setTelemetryEnabled(_ enabled: Bool, for serviceId: String) async -> SyncLink?
    func setLibrarySyncEnabled(_ enabled: Bool, for serviceId: String) async -> SyncLink?
    func pendingOperations(for serviceId: String, limit: Int) async -> [SyncOperation]
    func acknowledge(_ acks: [SyncAcknowledgement], sent: [SyncOperation], for serviceId: String) async
    func apply(_ changes: [SyncChange], from serviceId: String) async
    func clearPendingOperations(for serviceId: String) async
    func resetAndSeedLibrary(for serviceId: String) async
    func savedAlbumsCursor(for serviceId: String) async -> Int64
    func pendingSavedAlbums(limit: Int, for serviceId: String) async -> [SavedAlbumWire]
    func applySavedAlbums(_ exchange: SyncSavedAlbumsExchange, for serviceId: String) async -> Bool
    func listeningDeviceId(for serviceId: String) async -> String?
    func pendingSessions(limit: Int, for serviceId: String) async -> [ListeningSessionWire]
    func acknowledgeSessions(_ accepted: [SyncTelemetryAccepted], for serviceId: String) async
    func applyRemoteSessions(_ sessions: [ListeningSessionWire], for serviceId: String) async
    func purgeRemoteSessions(for serviceId: String) async
    func resetSentSessions(for serviceId: String) async
}

extension SyncStore {
    func links() async -> [SyncLink] {
        if let scoped = self as? any LinkedSyncStore { return await scoped.links() }
        return await link().map { [$0] } ?? []
    }
    func link(_ serviceId: String) async -> SyncLink? {
        if let scoped = self as? any LinkedSyncStore { return await scoped.link(serviceId) }
        guard let current = await link(), current.serviceId == serviceId else { return nil }
        return current
    }
    func saveLink(_ link: SyncLink) async {
        if let scoped = self as? any LinkedSyncStore { await scoped.saveLink(link) }
        else { await saveLink(Optional(link)) }
    }
    func removeLink(_ serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { await scoped.removeLink(serviceId) }
        else if await link(serviceId) != nil { await saveLink(nil) }
    }
    func commitExchangeLink(expectedDeviceId: String, cursor: Int64, telemetryCursor: Int64,
                            incomingPreferences: SyncPreferences?, for serviceId: String) async -> SyncLink? {
        if let scoped = self as? any LinkedSyncStore { return await scoped.commitExchangeLink(expectedDeviceId: expectedDeviceId, cursor: cursor, telemetryCursor: telemetryCursor, incomingPreferences: incomingPreferences, for: serviceId) }
        guard await link(serviceId) != nil else { return nil }
        return await commitExchangeLink(expectedDeviceId: expectedDeviceId, cursor: cursor, telemetryCursor: telemetryCursor, incomingPreferences: incomingPreferences)
    }
    func updateLinkEndpoint(expectedDeviceId: String, host: String?, port: Int?, name: String?, for serviceId: String) async -> SyncLink? {
        if let scoped = self as? any LinkedSyncStore { return await scoped.updateLinkEndpoint(expectedDeviceId: expectedDeviceId, host: host, port: port, name: name, for: serviceId) }
        guard await link(serviceId) != nil else { return nil }
        return await updateLinkEndpoint(expectedDeviceId: expectedDeviceId, host: host, port: port, name: name)
    }
    func telemetryEnabled(for serviceId: String) async -> Bool {
        if let scoped = self as? any LinkedSyncStore { return await scoped.telemetryEnabled(for: serviceId) }
        guard await link(serviceId) != nil else { return false }
        return await telemetryEnabled()
    }
    func setTelemetryEnabled(_ enabled: Bool, for serviceId: String) async -> SyncLink? {
        if let scoped = self as? any LinkedSyncStore { return await scoped.setTelemetryEnabled(enabled, for: serviceId) }
        guard var current = await link(serviceId) else { return nil }
        current.preferencesUpdatedAt = SyncPreferences.nextTimestamp(now: Int64(Date().timeIntervalSince1970 * 1000), storedPreferencesUpdatedAt: current.preferencesUpdatedAt)
        current.telemetryConfirmedAt = current.preferencesUpdatedAt
        if current.syncTelemetry != enabled { current.telemetryCursor = 0 }
        current.syncTelemetry = enabled
        await saveLink(Optional(current))
        return current
    }
    func setLibrarySyncEnabled(_ enabled: Bool, for serviceId: String) async -> SyncLink? {
        if let scoped = self as? any LinkedSyncStore { return await scoped.setLibrarySyncEnabled(enabled, for: serviceId) }
        guard var current = await link(serviceId) else { return nil }
        current.preferencesUpdatedAt = SyncPreferences.nextTimestamp(now: Int64(Date().timeIntervalSince1970 * 1000), storedPreferencesUpdatedAt: current.preferencesUpdatedAt)
        if enabled && !current.syncLibrary { current.cursor = 0 }
        current.syncLibrary = enabled
        await saveLink(Optional(current))
        return current
    }
    func pendingOperations(for serviceId: String, limit: Int) async -> [SyncOperation] {
        if let scoped = self as? any LinkedSyncStore { return await scoped.pendingOperations(for: serviceId, limit: limit) }
        guard await link(serviceId) != nil else { return [] }
        return await pendingOperations(limit: limit)
    }
    func acknowledge(_ acks: [SyncAcknowledgement], sent: [SyncOperation], for serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { return await scoped.acknowledge(acks, sent: sent, for: serviceId) }
        guard await link(serviceId) != nil else { return }
        await acknowledge(acks, sentOperations: sent)
    }
    func apply(_ changes: [SyncChange], from serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { return await scoped.apply(changes, from: serviceId) }
        guard await link(serviceId) != nil else { return }
        await apply(changes)
    }
    func clearPendingOperations(for serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { return await scoped.clearPendingOperations(for: serviceId) }
        guard await link(serviceId) != nil else { return }
        await clearPendingOperations()
    }
    func resetAndSeedLibrary(for serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { return await scoped.resetAndSeedLibrary(for: serviceId) }
        guard await link(serviceId) != nil else { return }
        await resetAndSeedLibrary()
    }
    func savedAlbumsCursor(for serviceId: String) async -> Int64 {
        if let scoped = self as? any LinkedSyncStore { return await scoped.savedAlbumsCursor(for: serviceId) }
        guard await link(serviceId) != nil else { return 0 }
        return await savedAlbumsCursor()
    }
    func pendingSavedAlbums(limit: Int, for serviceId: String) async -> [SavedAlbumWire] {
        if let scoped = self as? any LinkedSyncStore { return await scoped.pendingSavedAlbums(limit: limit, for: serviceId) }
        guard await link(serviceId) != nil else { return [] }
        return await pendingSavedAlbums(limit: limit)
    }
    func applySavedAlbums(_ exchange: SyncSavedAlbumsExchange, for serviceId: String) async -> Bool {
        if let scoped = self as? any LinkedSyncStore { return await scoped.applySavedAlbums(exchange, for: serviceId) }
        guard await link(serviceId) != nil else { return false }
        return await applySavedAlbums(exchange)
    }
    func listeningDeviceId(for serviceId: String) async -> String? {
        if let scoped = self as? any LinkedSyncStore { return await scoped.listeningDeviceId(for: serviceId) }
        guard await link(serviceId) != nil else { return nil }
        return await listeningDeviceId()
    }
    func pendingSessions(limit: Int, for serviceId: String) async -> [ListeningSessionWire] {
        if let scoped = self as? any LinkedSyncStore { return await scoped.pendingSessions(limit: limit, for: serviceId) }
        guard await link(serviceId) != nil else { return [] }
        return await pendingSessions(limit: limit)
    }
    func acknowledgeSessions(_ accepted: [SyncTelemetryAccepted], for serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { return await scoped.acknowledgeSessions(accepted, for: serviceId) }
        guard await link(serviceId) != nil else { return }
        await acknowledgeSessions(accepted)
    }
    func applyRemoteSessions(_ sessions: [ListeningSessionWire], for serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { return await scoped.applyRemoteSessions(sessions, for: serviceId) }
        guard await link(serviceId) != nil else { return }
        await applyRemoteSessions(sessions)
    }
    func purgeRemoteSessions(for serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { return await scoped.purgeRemoteSessions(for: serviceId) }
        guard await link(serviceId) != nil else { return }
        await purgeRemoteSessions()
    }
    func resetSentSessions(for serviceId: String) async {
        if let scoped = self as? any LinkedSyncStore { return await scoped.resetSentSessions(for: serviceId) }
        guard await link(serviceId) != nil else { return }
        await resetSentSessions()
    }
}
