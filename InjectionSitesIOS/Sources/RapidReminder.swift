import Foundation
import UserNotifications

enum RapidReminder {
    static let defaultMinutes = 20
    static let allowedMinutes = 1...180
    static let identifierPrefix = "insofina.rapid-reminder."

    static func eligible(_ record: RecordItem) -> Bool {
        record.mode == .INSULINA && record.insulinType == .RAPIDA
    }

    static func request(for record: RecordItem, minutes: Int, savedAt: Date, now: Date) throws -> UNNotificationRequest {
        guard eligible(record), allowedMinutes.contains(minutes) else { throw ReminderError.invalidSelection }
        let remaining = savedAt.addingTimeInterval(Double(minutes) * 60).timeIntervalSince(now)
        guard remaining > 0 else { throw ReminderError.expired }
        let content = UNMutableNotificationContent()
        content.title = "InSofina · Promemoria"
        content.body = "È trascorso il tempo impostato dopo la registrazione dell’insulina rapida."
        content.sound = .default
        content.userInfo = ["recordID": record.id]
        return UNNotificationRequest(identifier: identifierPrefix + record.id, content: content,
                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false))
    }
}

enum ReminderError: LocalizedError, Equatable {
    case denied, soundDisabled, invalidSelection, expired
    var errorDescription: String? {
        switch self {
        case .denied: return "Sveglia non attivata: consenti le notifiche di InSofina nelle Impostazioni dell’iPhone."
        case .soundDisabled: return "Sveglia non attivata: abilita avvisi e suoni per InSofina nelle Impostazioni dell’iPhone."
        case .invalidSelection: return "Scegli da 1 a 180 minuti per un promemoria dell’insulina rapida."
        case .expired: return "L’intervallo scelto è già trascorso. Puoi attivare nuovamente la sveglia."
        }
    }
    var needsSettings: Bool { self == .denied || self == .soundDisabled }
}

@MainActor struct RapidReminderScheduler {
    var authorize: () async throws -> Bool
    var soundAndAlertsEnabled: () async -> Bool
    var enqueue: (UNNotificationRequest) async throws -> Void
    var remove: ([String]) -> Void
    var now: () -> Date = Date.init

    static let live = RapidReminderScheduler(
        authorize: { try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) },
        soundAndAlertsEnabled: {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return settings.soundSetting == .enabled && settings.alertSetting == .enabled
        },
        enqueue: { try await UNUserNotificationCenter.current().add($0) },
        remove: {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: $0)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: $0)
        })

    func schedule(record: RecordItem, minutes: Int, savedAt: Date) async throws -> Date {
        // Validate before requesting permissions; re-evaluate elapsed time afterwards.
        _ = try RapidReminder.request(for: record, minutes: minutes, savedAt: savedAt, now: now())
        guard try await authorize() else { throw ReminderError.denied }
        guard await soundAndAlertsEnabled() else { throw ReminderError.soundDisabled }
        let request = try RapidReminder.request(for: record, minutes: minutes, savedAt: savedAt, now: now())
        try await enqueue(request)
        return savedAt.addingTimeInterval(Double(minutes) * 60)
    }

    func cancel(recordIDs: Set<String>) {
        guard !recordIDs.isEmpty else { return }
        remove(recordIDs.map { RapidReminder.identifierPrefix + $0 })
    }
}

enum ReminderOutcome: Equatable {
    case notRequested
    case scheduled(Date)
    case failed(String, needsSettings: Bool)
}

@MainActor enum EntrySaveCoordinator {
    static func save(_ record: RecordItem, to store: StateStore, reminderMinutes: Int?,
                     scheduler: RapidReminderScheduler) async throws -> ReminderOutcome {
        try store.add(record)
        // Notification failure must never roll back a successful injection record
        // or require saving it again (which would create a duplicate).
        guard let minutes = reminderMinutes, RapidReminder.eligible(record) else { return .notRequested }
        return await schedule(record, minutes: minutes, scheduler: scheduler)
    }

    static func schedule(_ record: RecordItem, minutes: Int, scheduler: RapidReminderScheduler) async -> ReminderOutcome {
        let savedAt = scheduler.now()
        do { return .scheduled(try await scheduler.schedule(record: record, minutes: minutes, savedAt: savedAt)) }
        catch {
            return .failed((error as? ReminderError)?.localizedDescription ?? "Sveglia non attivata. Riprova.",
                           needsSettings: (error as? ReminderError)?.needsSettings ?? false)
        }
    }
}
