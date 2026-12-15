import XCTest
import UserNotifications
@testable import InSofina

@MainActor final class RapidReminderTests: XCTestCase {
    let instant = Date(timeIntervalSince1970: 2_000_000_000)
    func rapid(_ id: String = "rapid-test") -> RecordItem {
        RecordItem(area: .RIGHT_ARM, zone: 0, mode: .INSULINA, insulinType: .RAPIDA,
                   eventDateTime: 1_700_000_000_000, id: id)
    }
    func temporaryStore(writer: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) -> StateStore {
        StateStore(file: FileManager.default.temporaryDirectory.appendingPathComponent("reminder-tests-\(UUID().uuidString)/state.json"), writer: writer)
    }

    func testDefaultDelaySoundAndPersistentIdentifier() throws {
        XCTAssertEqual(RapidReminder.defaultMinutes, 20)
        let record = rapid()
        let request = try RapidReminder.request(for: record, minutes: RapidReminder.defaultMinutes, savedAt: instant, now: instant)
        let trigger = try XCTUnwrap(request.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 1200)
        XCTAssertFalse(trigger.repeats)
        XCTAssertNotNil(request.content.sound)
        XCTAssertEqual(request.identifier, RapidReminder.identifierPrefix + record.id)
        XCTAssertEqual(request.content.userInfo["recordID"] as? String, record.id)
        XCTAssertEqual(try RapidReminder.request(for: record, minutes: 35, savedAt: instant, now: instant).identifier, request.identifier)
        XCTAssertNotEqual(try RapidReminder.request(for: rapid("second"), minutes: 20, savedAt: instant, now: instant).identifier, request.identifier)
    }

    func testCustomDelayCountsFromSaveNotBackdatedEventOrPermissionCompletion() throws {
        let request = try RapidReminder.request(for: rapid(), minutes: 35, savedAt: instant, now: instant.addingTimeInterval(17))
        XCTAssertEqual((request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval, 35 * 60 - 17)
        for minutes in [1, 180] {
            let request = try RapidReminder.request(for: rapid(), minutes: minutes, savedAt: instant, now: instant)
            XCTAssertEqual((request.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval, Double(minutes * 60))
        }
        for minutes in [0, -1, 181] {
            XCTAssertThrowsError(try RapidReminder.request(for: rapid(), minutes: minutes, savedAt: instant, now: instant))
        }
        XCTAssertThrowsError(try RapidReminder.request(for: rapid(), minutes: 20, savedAt: instant, now: instant.addingTimeInterval(1200)))
    }

    func testSaveCompletesBeforeNotificationIsEnqueued() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }
        let record = rapid()
        var requests: [UNNotificationRequest] = []
        let scheduler = RapidReminderScheduler(authorize: {
            XCTAssertEqual(store.state.records.map(\.id), [record.id])
            let persisted = try JSONDecoder().decode(AppState.self, from: Data(contentsOf: store.file))
            XCTAssertEqual(persisted.records.map(\.id), [record.id])
            return true
        }, soundAndAlertsEnabled: { true }, enqueue: { requests.append($0) }, remove: { _ in }, now: { self.instant })
        let result = try await EntrySaveCoordinator.save(record, to: store, reminderMinutes: 20, scheduler: scheduler)
        XCTAssertEqual(result, .scheduled(instant.addingTimeInterval(1200)))
        XCTAssertEqual(requests.count, 1)
    }

    func testFailedStorageNeverRequestsPermissionOrSchedules() async {
        let store = temporaryStore(writer: { _, _ in throw AppError.persistence })
        defer { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }
        var authorized = false
        var enqueued = false
        let scheduler = RapidReminderScheduler(authorize: { authorized = true; return true },
            soundAndAlertsEnabled: { true }, enqueue: { _ in enqueued = true }, remove: { _ in }, now: { self.instant })
        do {
            _ = try await EntrySaveCoordinator.save(rapid(), to: store, reminderMinutes: 20, scheduler: scheduler)
            XCTFail("Un errore di scrittura deve interrompere il salvataggio")
        } catch { }
        XCTAssertFalse(authorized); XCTAssertFalse(enqueued); XCTAssertTrue(store.state.records.isEmpty)
    }

    func testDeniedPermissionKeepsRecordAndRetryDoesNotDuplicateIt() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }
        var allowed = false
        var requests: [UNNotificationRequest] = []
        let scheduler = RapidReminderScheduler(authorize: { allowed }, soundAndAlertsEnabled: { true },
            enqueue: { requests.append($0) }, remove: { _ in }, now: { self.instant })
        let record = rapid()
        let result = try await EntrySaveCoordinator.save(record, to: store, reminderMinutes: 20, scheduler: scheduler)
        guard case .failed(_, needsSettings: true) = result else { return XCTFail("Deve segnalare il permesso negato") }
        XCTAssertEqual(store.state.records.count, 1); XCTAssertTrue(requests.isEmpty)
        allowed = true
        let retry = await EntrySaveCoordinator.schedule(record, minutes: 20, scheduler: scheduler)
        XCTAssertEqual(retry, .scheduled(instant.addingTimeInterval(1200)))
        XCTAssertEqual(store.state.records.count, 1); XCTAssertEqual(requests.count, 1)
    }

    func testSilentPermissionAndSchedulingErrorsAreNotReportedAsSuccess() async throws {
        let noSound = RapidReminderScheduler(authorize: { true }, soundAndAlertsEnabled: { false },
            enqueue: { _ in XCTFail("Non deve programmare una sveglia sonora senza suono") }, remove: { _ in }, now: { self.instant })
        let silent = await EntrySaveCoordinator.schedule(rapid(), minutes: 20, scheduler: noSound)
        guard case .failed(_, needsSettings: true) = silent else { return XCTFail("Deve indicare i suoni disabilitati") }
        let failed = RapidReminderScheduler(authorize: { true }, soundAndAlertsEnabled: { true },
            enqueue: { _ in throw AppError.persistence }, remove: { _ in }, now: { self.instant })
        let outcome = await EntrySaveCoordinator.schedule(rapid(), minutes: 20, scheduler: failed)
        guard case .failed(_, needsSettings: false) = outcome else { return XCTFail("Non deve mostrare sveglia attiva se iOS rifiuta la richiesta") }
    }

    func testDisabledReminderBasalAndSensorNeverRequestNotifications() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }
        let scheduler = RapidReminderScheduler(authorize: { XCTFail("Permesso non richiesto per questi casi"); return false },
            soundAndAlertsEnabled: { true }, enqueue: { _ in XCTFail("Nessun promemoria atteso") }, remove: { _ in })
        let disabled = try await EntrySaveCoordinator.save(rapid(), to: store, reminderMinutes: nil, scheduler: scheduler)
        XCTAssertEqual(disabled, .notRequested)
        for record in [RecordItem(area: .LEFT_ARM, zone: 1, mode: .INSULINA, insulinType: .BASALE, eventDateTime: 1),
                       RecordItem(area: .LEFT_ARM, zone: 1, mode: .SENSORE, eventDateTime: 1)] {
            let outcome = try await EntrySaveCoordinator.save(record, to: store, reminderMinutes: 20, scheduler: scheduler)
            XCTAssertEqual(outcome, .notRequested)
        }
        XCTAssertEqual(store.state.records.count, 3)
    }

    func testCancelRemovesOnlySelectedRecordIdentifiers() {
        var removed: [String] = []
        let scheduler = RapidReminderScheduler(authorize: { true }, soundAndAlertsEnabled: { true }, enqueue: { _ in }, remove: { removed += $0 })
        scheduler.cancel(recordIDs: [])
        XCTAssertTrue(removed.isEmpty)
        scheduler.cancel(recordIDs: ["a", "b"])
        XCTAssertEqual(Set(removed), [RapidReminder.identifierPrefix + "a", RapidReminder.identifierPrefix + "b"])
    }
}
