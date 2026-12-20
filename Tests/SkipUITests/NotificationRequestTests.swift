// Copyright 2026 Skip
import Foundation
import SwiftUI
import XCTest

#if SKIP
import android.content.Context
import android.os.Build
import androidx.work.Configuration
import androidx.work.Data
import androidx.work.ListenableWorker
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.concurrent.futures.CallbackToFutureAdapter
import com.google.common.util.concurrent.ListenableFuture
import java.util.concurrent.TimeUnit
#endif

final class NotificationRequestTests: SkipUITestCase {
    #if SKIP
    private var context: Context {
        return ProcessInfo.processInfo.androidContext
    }

    private func workManager() -> WorkManager {
        if !WorkManager.isInitialized() {
            let configuration = Configuration.Builder()
                .setExecutor(DirectExecutor())
                .build()
            WorkManager.initialize(context, configuration)
        }
        let workManager = WorkManager.getInstance(context)
        workManager.cancelAllWork().result.get()
        workManager.pruneWork().result.get()
        context.getSharedPreferences("__skip_usernotifications", Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences("__skip_usernotifications_requests", Context.MODE_PRIVATE).edit().clear().commit()
        UNUserNotificationCenter.earlierVersionsWork = nil
        return workManager
    }

    private func states(tag: String, _ workManager: WorkManager) -> [String] {
        var states: [String] = []
        let iterator = workManager.getWorkInfosByTag(tag).get().iterator()
        while iterator.hasNext() {
            states.append((iterator.next() as! WorkInfo).state.name)
        }
        return states.sorted()
    }

    private func enqueue(_ identifier: String, inDays days: Double?) {
        let date: Date? = days == nil ? nil : Date().addingTimeInterval(days! * 86400)
        UNUserNotificationCenter.enqueueRequest(identifier: identifier, data: Data.Builder().putString("title", identifier).build(), date: date, context: context)
    }

    private func savedDate(_ identifier: String) -> Int64 {
        return context.getSharedPreferences("__skip_usernotifications", Context.MODE_PRIVATE).getLong("date_" + identifier, 0)
    }

    private func add(_ request: UNNotificationRequest) async throws {
        try await UNUserNotificationCenter.current().add(request)
    }

    private func dailyRequest(_ identifier: String, hour: Int) -> UNNotificationRequest {
        var components = DateComponents()
        components.hour = hour
        components.minute = 0
        let content = UNMutableNotificationContent()
        content.title = identifier
        return UNNotificationRequest(identifier: identifier, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true))
    }

    /// The result of an operation that failed with `error`, as WorkManager completes one whose transaction threw.
    private func failedResult(_ error: java.lang.Exception) -> ListenableFuture<androidx.work.Operation.State.SUCCESS> {
        return CallbackToFutureAdapter.getFuture { completer in
            completer.setException(error)
            return "failed enqueue"
        }
    }

    private func savedIdentifiers() -> Set<String> {
        var identifiers: Set<String> = []
        let saved = context.getSharedPreferences("__skip_usernotifications", Context.MODE_PRIVATE).getStringSet("ids", nil)
        if let iterator = saved?.iterator() {
            while iterator.hasNext() {
                identifiers.insert(iterator.next() as! String)
            }
        }
        return identifiers
    }

    private func enqueuedWork(_ identifier: String, _ workManager: WorkManager) -> [WorkInfo] {
        var work: [WorkInfo] = []
        let iterator = workManager.getWorkInfosByTag(UNUserNotificationCenter.workName(identifier)).get().iterator()
        while iterator.hasNext() {
            let info = iterator.next() as! WorkInfo
            if info.state == WorkInfo.State.ENQUEUED {
                work.append(info)
            }
        }
        return work
    }
    #endif

    private let paris = TimeZone(identifier: "Europe/Paris")!
    private let newYork = TimeZone(identifier: "America/New_York")!

    private var eightOClock: DateComponents {
        var components = DateComponents()
        components.hour = 8
        components.minute = 0
        return components
    }

    func testCalendarTriggerKeepsItsWallClockTimeAcrossDaylightSaving() throws {
        #if !SKIP
        throw XCTSkip("SkipUI's calendar trigger is Android's")
        #else
        // 08:00 in Paris on the days before the clocks change, and on the days they change.
        let springEve = Date(timeIntervalSince1970: 1774681200.0)
        let springDay = Date(timeIntervalSince1970: 1774764000.0)
        let autumnEve = Date(timeIntervalSince1970: 1792821600.0)
        let autumnDay = Date(timeIntervalSince1970: 1792911600.0)
        XCTAssertEqual(UNCalendarNotificationTrigger.nextDate(matching: eightOClock, after: springEve, in: paris), springDay)
        XCTAssertEqual(UNCalendarNotificationTrigger.nextDate(matching: eightOClock, after: autumnEve, in: paris), autumnDay)
        #endif
    }

    func testCalendarTriggerFiresAtItsWallClockTimeInTheCurrentZone() throws {
        #if !SKIP
        throw XCTSkip("SkipUI's calendar trigger is Android's")
        #else
        // 08:00 in Paris is 03:00 in New York, where the next 08:00 is five hours later.
        let parisMorning = Date(timeIntervalSince1970: 1774681200.0)
        XCTAssertEqual(UNCalendarNotificationTrigger.nextDate(matching: eightOClock, after: parisMorning, in: newYork), Date(timeIntervalSince1970: 1774699200.0))

        // Components that name a zone keep it.
        var parisEight = eightOClock
        parisEight.timeZone = paris
        XCTAssertEqual(UNCalendarNotificationTrigger.nextDate(matching: parisEight, after: parisMorning.addingTimeInterval(-60.0), in: newYork), parisMorning)
        #endif
    }

    func testCalendarTriggerCrossesTheBridgeAsNamedComponents() throws {
        #if !SKIP
        throw XCTSkip("SkipUI's calendar trigger is Android's")
        #else
        var components = eightOClock
        components.weekday = 2
        components.timeZone = paris
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        XCTAssertEqual(trigger.bridgedComponents, ["hour": 8, "minute": 0, "weekday": 2])
        XCTAssertEqual(trigger.bridgedTimeZoneIdentifier, "Europe/Paris")

        let rebuilt = UNCalendarNotificationTrigger.bridgedTrigger(components: trigger.bridgedComponents, timeZoneIdentifier: trigger.bridgedTimeZoneIdentifier, repeats: true)
        let rebuiltComponents = rebuilt.dateComponents as! DateComponents
        XCTAssertEqual(rebuiltComponents.hour, 8)
        XCTAssertEqual(rebuiltComponents.minute, 0)
        XCTAssertEqual(rebuiltComponents.weekday, 2)
        XCTAssertNil(rebuiltComponents.day)
        XCTAssertEqual(rebuiltComponents.timeZone?.identifier, "Europe/Paris")
        XCTAssertTrue(rebuilt.repeats)
        #endif
    }

    func testRepeatingRequestRecursAtItsNextLocalOccurrence() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let springEve = Date(timeIntervalSince1970: 1774681200.0)
        let builder = Data.Builder().putLong(UNUserNotificationCenter.fireDateKey, Int64(1774681200000))
        UNUserNotificationCenter.putRequestFields(of: dailyRequest("daily", hour: 8), into: builder)
        let data = builder.build()

        // Delivered on time, and delivered late: either way the next occurrence is the next 08:00 in Paris.
        XCTAssertEqual(UNUserNotificationCenter.nextOccurrence(of: data, after: springEve, in: paris), Date(timeIntervalSince1970: 1774764000.0))
        XCTAssertEqual(UNUserNotificationCenter.nextOccurrence(of: data, after: springEve.addingTimeInterval(3600.0), in: paris), Date(timeIntervalSince1970: 1774764000.0))
        // After a move to New York, it is the next 08:00 there.
        XCTAssertEqual(UNUserNotificationCenter.nextOccurrence(of: data, after: springEve, in: newYork), Date(timeIntervalSince1970: 1774699200.0))

        // A repeating interval keeps its period from the occurrence it was due at.
        let intervalBuilder = Data.Builder().putLong(UNUserNotificationCenter.fireDateKey, Int64(1774681200000))
        UNUserNotificationCenter.putRequestFields(of: UNNotificationRequest(identifier: "hourly", content: UNMutableNotificationContent(), trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600.0, repeats: true)), into: intervalBuilder)
        XCTAssertEqual(UNUserNotificationCenter.nextOccurrence(of: intervalBuilder.build(), after: springEve.addingTimeInterval(5400.0), in: paris), springEve.addingTimeInterval(7200.0))
        #endif
    }

    func testDeliveredRepeatingRequestEnqueuesItsNextOccurrence() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        let request = dailyRequest("daily", hour: 8)
        try await add(request)
        let first = try XCTUnwrap(UNUserNotificationCenter.savedRequestData(identifier: "daily", context: context))
        let firstDate = savedDate("daily")

        // What NotificationWorker does once it has posted the notification.
        UNUserNotificationCenter.scheduleNextOccurrence(of: first, context: context)

        let firstOccurrence = Date(timeIntervalSince1970: Double(firstDate) / 1000.0)
        let expected = UNCalendarNotificationTrigger.nextDate(matching: eightOClock, after: firstOccurrence, in: TimeZone.current)!
        XCTAssertEqual(savedDate("daily"), expected.currentTimeMillis)
        XCTAssertGreaterThan(savedDate("daily"), firstDate)
        XCTAssertEqual(enqueuedWork("daily", workManager).count, 1)
        // The same request carries on, so its next occurrence is scheduled the same way.
        let second = try XCTUnwrap(UNUserNotificationCenter.savedRequestData(identifier: "daily", context: context))
        XCTAssertEqual(second.getString(UNUserNotificationCenter.generationKey), first.getString(UNUserNotificationCenter.generationKey))
        #endif
    }

    func testRemovedOrReplacedRequestEndsItsChain() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        try await add(dailyRequest("daily", hour: 8))
        let removed = try XCTUnwrap(UNUserNotificationCenter.savedRequestData(identifier: "daily", context: context))
        UNUserNotificationCenter.removePendingRequests(identifiers: ["daily"], context: context)
        // An occurrence that was running when the request was removed schedules nothing.
        UNUserNotificationCenter.scheduleNextOccurrence(of: removed, context: context)
        XCTAssertTrue(enqueuedWork("daily", workManager).isEmpty)
        XCTAssertNil(UNUserNotificationCenter.savedRequestData(identifier: "daily", context: context))

        try await add(dailyRequest("daily", hour: 8))
        let replaced = try XCTUnwrap(UNUserNotificationCenter.savedRequestData(identifier: "daily", context: context))
        try await add(dailyRequest("daily", hour: 9))
        let replacementDate = savedDate("daily")
        // An occurrence of the replaced request leaves the replacement as it is.
        UNUserNotificationCenter.scheduleNextOccurrence(of: replaced, context: context)
        XCTAssertEqual(savedDate("daily"), replacementDate)
        XCTAssertEqual(enqueuedWork("daily", workManager).count, 1)
        let saved = try XCTUnwrap(UNUserNotificationCenter.savedRequestData(identifier: "daily", context: context))
        XCTAssertEqual(UNUserNotificationCenter.calendarComponents(from: saved).hour, 9)
        #endif
    }

    func testDeliveredOneShotRequestIsForgotten() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let _ = workManager()
        try await add(UNNotificationRequest(identifier: "once", content: UNMutableNotificationContent(), trigger: UNTimeIntervalNotificationTrigger(timeInterval: 60.0, repeats: false)))
        let data = try XCTUnwrap(UNUserNotificationCenter.savedRequestData(identifier: "once", context: context))
        UNUserNotificationCenter.scheduleNextOccurrence(of: data, context: context)
        XCTAssertNil(UNUserNotificationCenter.savedRequestData(identifier: "once", context: context))
        #endif
    }

    func testPendingRequestsCarryTheirTriggers() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let _ = workManager()
        let content = UNMutableNotificationContent()
        content.title = "Hydrate"
        content.userInfo = ["link": "app://water"]
        content.interruptionLevel = UNNotificationInterruptionLevel.timeSensitive
        content.sound = nil
        try await add(UNNotificationRequest(identifier: "hydrate", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600.0, repeats: false)))
        let hydrateDate = savedDate("hydrate")
        try await add(dailyRequest("daily", hour: 8))

        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests().map { $0 as! UNNotificationRequest }
        XCTAssertEqual(pending.map { $0.identifier }.sorted(), ["daily", "hydrate"])

        let hydrate = try XCTUnwrap(pending.first { $0.identifier == "hydrate" })
        let interval = try XCTUnwrap(hydrate.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(interval.timeInterval, 3600.0)
        // The date it was scheduled for, however long after scheduling it is read.
        XCTAssertEqual(interval.nextTriggerDate()?.currentTimeMillis, hydrateDate)
        XCTAssertEqual(hydrate.content.title, "Hydrate")
        XCTAssertEqual(hydrate.content.userInfo["link"] as? String, "app://water")
        XCTAssertEqual(hydrate.content.interruptionLevel, UNNotificationInterruptionLevel.timeSensitive)
        XCTAssertNil(hydrate.content.sound)

        let daily = try XCTUnwrap(pending.first { $0.identifier == "daily" })
        let calendar = try XCTUnwrap(daily.bridgedCalendarTrigger)
        XCTAssertTrue(calendar.repeats)
        XCTAssertEqual(calendar.bridgedComponents, ["hour": 8, "minute": 0])

        // A removal shows at once, before WorkManager has applied it.
        UNUserNotificationCenter.removePendingRequests(identifiers: ["hydrate"], context: context)
        let remaining = await UNUserNotificationCenter.current().pendingNotificationRequests().map { ($0 as! UNNotificationRequest).identifier }
        XCTAssertEqual(remaining, ["daily"])
        #endif
    }

    func testTimeZoneChangeRearmsCalendarRequests() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        try await add(dailyRequest("daily", hour: 8))
        try await add(UNNotificationRequest(identifier: "once", content: UNMutableNotificationContent(), trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600.0, repeats: false)))
        let intervalDate = savedDate("once")

        await UNUserNotificationCenter.rearmCalendarRequests(in: newYork, context: context)

        let expected = UNCalendarNotificationTrigger.nextDate(matching: eightOClock, after: Date(), in: newYork)!
        XCTAssertEqual(Double(savedDate("daily")), Double(expected.currentTimeMillis), accuracy: 5000.0)
        XCTAssertEqual(savedDate("once"), intervalDate)
        XCTAssertEqual(enqueuedWork("daily", workManager).count, 1)
        #endif
    }

    func testZoneOrClockChangeRearmsOnlyCalendarRequestsStillAhead() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        // Noon in Paris on 1 July 2026, 06:00 in New York: the next 08:00 is tomorrow in Paris and today in New York.
        let now = Date(timeIntervalSince1970: 1782900000.0)
        let parisEight = UNCalendarNotificationTrigger.nextDate(matching: eightOClock, after: now, in: paris)!
        let newYorkEight = UNCalendarNotificationTrigger.nextDate(matching: eightOClock, after: now, in: newYork)!
        let builder = Data.Builder()
        UNUserNotificationCenter.putRequestFields(of: dailyRequest("daily", hour: 8), into: builder)
        let queued = builder.putLong(UNUserNotificationCenter.fireDateKey, parisEight.currentTimeMillis).build()

        // The zone changed: the work moves to 08:00 there.
        XCTAssertEqual(UNUserNotificationCenter.rearmedDate(of: queued, at: now, in: newYork), newYorkEight)
        // The clock was set and the occurrence is where it was: the work is enqueued again, with its delay
        // counted from the new clock.
        XCTAssertEqual(UNUserNotificationCenter.rearmedDate(of: queued, at: now, in: paris), parisEight)
        // The occurrence is due and the system has not run its work yet: the work stays and posts it.
        XCTAssertNil(UNUserNotificationCenter.rearmedDate(of: queued, at: parisEight.addingTimeInterval(60.0), in: newYork))

        let intervalBuilder = Data.Builder()
        UNUserNotificationCenter.putRequestFields(of: UNNotificationRequest(identifier: "once", content: UNMutableNotificationContent(), trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600.0, repeats: false)), into: intervalBuilder)
        let interval = intervalBuilder.putLong(UNUserNotificationCenter.fireDateKey, parisEight.currentTimeMillis).build()
        XCTAssertNil(UNUserNotificationCenter.rearmedDate(of: interval, at: now, in: newYork))
        #endif
    }

    func testFiredIntervalTriggerHasANextDateOnlyWhenItRepeats() throws {
        #if !SKIP
        throw XCTSkip("A trigger carries its fire date on Android")
        #else
        let fired = Date().addingTimeInterval(-90.0)
        let once = UNTimeIntervalNotificationTrigger(timeInterval: 60.0, repeats: false)
        once.fireDate = fired
        XCTAssertNil(once.nextTriggerDate())

        let repeating = UNTimeIntervalNotificationTrigger(timeInterval: 60.0, repeats: true)
        repeating.fireDate = fired
        XCTAssertEqual(repeating.nextTriggerDate(), fired.addingTimeInterval(120.0))

        let pending = UNTimeIntervalNotificationTrigger(timeInterval: 60.0, repeats: false)
        pending.fireDate = fired.addingTimeInterval(3600.0)
        XCTAssertEqual(pending.nextTriggerDate(), fired.addingTimeInterval(3600.0))
        #endif
    }

    func testSchedulingNeedsNoActivity() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let _ = workManager()
        // UIApplication is made on the main thread, as an app makes it before any of this runs.
        let activity = await MainActor.run { UIApplication.shared.androidActivity }
        XCTAssertNil(activity)
        let center = UNUserNotificationCenter.current()
        let delegate = PresentingDelegate()
        center.delegate = delegate

        try await center.add(UNNotificationRequest(identifier: "reminder", content: UNMutableNotificationContent(), trigger: UNTimeIntervalNotificationTrigger(timeInterval: 3600.0, repeats: false)))
        let pending = await center.pendingNotificationRequests().map { ($0 as! UNNotificationRequest).identifier }
        XCTAssertEqual(pending, ["reminder"])
        center.removePendingNotificationRequests(withIdentifiers: ["reminder"])
        let afterRemoval = await center.pendingNotificationRequests()
        XCTAssertTrue(afterRemoval.isEmpty)
        center.delegate = nil

        // Without an activity no prompt can be shown, so nothing is recorded as denied.
        UserDefaults.standard.removeObject(forKey: "UNNotificationPermissionDenied")
        let granted = try await center.requestAuthorization(options: [.alert])
        if Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !granted {
            XCTAssertFalse(UserDefaults.standard.bool(forKey: "UNNotificationPermissionDenied"))
            let status = await center.notificationSettings().authorizationStatus
            XCTAssertNotEqual(status, UNAuthorizationStatus.denied)
        }
        #endif
    }

    func testFailedEnqueueThrowsAndLeavesNoRequest() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        let builder = Data.Builder()
            .putString("title", "Reminder")
            .putString(NotificationWorker.identifierKey, "reminder")
        let date = Date().addingTimeInterval(3600.0)
        // The work an earlier request queued, which a failed replacement leaves in place, and the replacement's saved data.
        UNUserNotificationCenter.enqueueRequest(identifier: "reminder", data: builder.build(), date: date, context: context, generation: "failed").result.get()

        // On Android a catch block also catches assertion failures, so what was thrown is checked after it.
        var thrown: Error? = nil
        do {
            try await UNUserNotificationCenter.queued(failedResult(java.io.IOException("disk full")), identifier: "reminder", generation: "failed", context: context)
        } catch {
            thrown = error
        }
        let error = try XCTUnwrap(thrown, "a failed enqueue must throw")
        // The operation's own error, unwrapped from the future's ExecutionException. Coroutines and the Error bridge
        // may each wrap it again, so the whole cause chain is read.
        var sawOperationError = false
        var sawFutureWrapper = false
        var throwable = error as? kotlin.Throwable
        while throwable != nil {
            sawOperationError = sawOperationError || throwable is java.io.IOException
            sawFutureWrapper = sawFutureWrapper || throwable is java.util.concurrent.ExecutionException
            throwable = throwable?.cause
        }
        XCTAssertTrue(sawOperationError, "\(error)")
        XCTAssertFalse(sawFutureWrapper, "\(error)")

        XCTAssertNil(UNUserNotificationCenter.savedRequestData(identifier: "reminder", context: context))
        XCTAssertEqual(savedDate("reminder"), Int64(0))
        XCTAssertFalse(savedIdentifiers().contains("reminder"))
        XCTAssertTrue(enqueuedWork("reminder", workManager).isEmpty)
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        XCTAssertTrue(pending.isEmpty)
        #endif
    }

    func testFailedEnqueueLeavesALaterRequestInPlace() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        let data = Data.Builder().putString(NotificationWorker.identifierKey, "reminder").build()
        UNUserNotificationCenter.enqueueRequest(identifier: "reminder", data: data, date: Date().addingTimeInterval(3600.0), context: context, generation: "failed").result.get()
        let replacement = UNUserNotificationCenter.enqueueRequest(identifier: "reminder", data: data, date: Date().addingTimeInterval(7200.0), context: context, generation: "replacement")
        try await UNUserNotificationCenter.queued(replacement.result, identifier: "reminder", generation: "replacement", context: context)
        let replacementDate = savedDate("reminder")

        // The earlier add learns of its failure only after the replacement was saved.
        var threw = false
        do {
            try await UNUserNotificationCenter.queued(failedResult(java.io.IOException("disk full")), identifier: "reminder", generation: "failed", context: context)
        } catch {
            threw = true
        }
        XCTAssertTrue(threw, "a failed enqueue must throw")

        let saved = try XCTUnwrap(UNUserNotificationCenter.savedRequestData(identifier: "reminder", context: context))
        XCTAssertEqual(saved.getString(UNUserNotificationCenter.generationKey), "replacement")
        XCTAssertEqual(savedDate("reminder"), replacementDate)
        XCTAssertTrue(savedIdentifiers().contains("reminder"))
        XCTAssertEqual(enqueuedWork("reminder", workManager).count, 1)
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests().map { ($0 as! UNNotificationRequest).identifier }
        XCTAssertEqual(pending, ["reminder"])
        #endif
    }

    func testFailedReplacementOfADeliveredNotificationKeepsItRemovable() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        // The notification a one-shot request posted a minute ago, tracked as NotificationWorker leaves it.
        let deliveredMillis = Date().addingTimeInterval(-60.0).currentTimeMillis
        let ids = java.util.HashSet<String>()
        ids.add("reminder")
        context.getSharedPreferences("__skip_usernotifications", Context.MODE_PRIVATE).edit()
            .putStringSet("ids", ids)
            .putLong("date_reminder", deliveredMillis)
            .commit()
        let notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as! android.app.NotificationManager
        notificationManager.createNotificationChannel(android.app.NotificationChannel("test", "Test", android.app.NotificationManager.IMPORTANCE_DEFAULT))
        let posted = android.app.Notification.Builder(context, "test")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("Reminder")
            .build()
        notificationManager.notify("reminder".hashValue, posted)

        let data = Data.Builder().putString(NotificationWorker.identifierKey, "reminder").build()
        UNUserNotificationCenter.enqueueRequest(identifier: "reminder", data: data, date: Date().addingTimeInterval(3600.0), context: context, generation: "failed").result.get()
        var threw = false
        do {
            try await UNUserNotificationCenter.queued(failedResult(java.io.IOException("disk full")), identifier: "reminder", generation: "failed", context: context)
        } catch {
            threw = true
        }
        XCTAssertTrue(threw, "a failed enqueue must throw")

        // The replacement left no request, and the notification it would have replaced is still listed as delivered.
        XCTAssertNil(UNUserNotificationCenter.savedRequestData(identifier: "reminder", context: context))
        XCTAssertTrue(enqueuedWork("reminder", workManager).isEmpty)
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(savedDate("reminder"), deliveredMillis)
        let delivered = await UNUserNotificationCenter.current().deliveredNotifications().map { ($0 as! UNNotification).request.identifier }
        XCTAssertEqual(delivered, ["reminder"])

        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        XCTAssertEqual(notificationManager.getActiveNotifications().size, 0)
        let afterRemoval = await UNUserNotificationCenter.current().deliveredNotifications()
        XCTAssertTrue(afterRemoval.isEmpty)
        XCTAssertFalse(savedIdentifiers().contains("reminder"))
        #endif
    }

    func testEarlierVersionsWorkIsLookedUpUntilNoneIsLeft() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        workManager.enqueue(OneTimeWorkRequestBuilder<NotificationWorker>().setInitialDelay(1, TimeUnit.DAYS).addTag("reminder").build()).result.get()
        await UNUserNotificationCenter.cancelWorkOfEarlierVersions(identifiers: ["reminder"], context: context)
        XCTAssertEqual(states(tag: "reminder", workManager), ["CANCELLED"])

        // None is left, so a later call looks nothing up, even in a new process.
        UNUserNotificationCenter.earlierVersionsWork = nil
        workManager.enqueue(OneTimeWorkRequestBuilder<NotificationWorker>().setInitialDelay(1, TimeUnit.DAYS).addTag("other").build()).result.get()
        await UNUserNotificationCenter.cancelWorkOfEarlierVersions(identifiers: ["other"], context: context)
        XCTAssertEqual(states(tag: "other", workManager), ["ENQUEUED"])
        #endif
    }

    func testEachInterruptionLevelHasItsChannel() throws {
        #if !SKIP
        throw XCTSkip("Notification channels are Android's")
        #else
        let active = NotificationWorker.channel(level: UNNotificationInterruptionLevel.active, silent: false)
        XCTAssertEqual(active.id, "tools.skip.firebase.messaging")
        XCTAssertEqual(active.importance, android.app.NotificationManager.IMPORTANCE_DEFAULT)
        let passive = NotificationWorker.channel(level: UNNotificationInterruptionLevel.passive, silent: false)
        XCTAssertEqual(passive.importance, android.app.NotificationManager.IMPORTANCE_LOW)
        let timeSensitive = NotificationWorker.channel(level: UNNotificationInterruptionLevel.timeSensitive, silent: false)
        XCTAssertEqual(timeSensitive.importance, android.app.NotificationManager.IMPORTANCE_HIGH)
        let silent = NotificationWorker.channel(level: UNNotificationInterruptionLevel.active, silent: true)
        XCTAssertTrue(silent.silent)
        XCTAssertNotEqual(silent.id, active.id)
        XCTAssertNotEqual(timeSensitive.id, active.id)
        XCTAssertFalse(NotificationWorker.isUserInfoKey(UNUserNotificationCenter.fireDateKey))
        XCTAssertFalse(NotificationWorker.isUserInfoKey(NotificationWorker.identifierKey))
        XCTAssertTrue(NotificationWorker.isUserInfoKey("link"))
        #endif
    }

    func testRequestReplacesOnlyItsOwnWork() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        let unrelated = OneTimeWorkRequestBuilder<UnrelatedWorker>().setInitialDelay(1, TimeUnit.DAYS).addTag("daily").build()
        workManager.enqueue(unrelated).result.get()

        enqueue("daily", inDays: 1)
        enqueue("daily", inDays: 2)

        XCTAssertEqual(workManager.getWorkInfoById(unrelated.id).get()?.state, WorkInfo.State.ENQUEUED)
        // Unique work with REPLACE deletes the work it replaces.
        XCTAssertEqual(states(tag: UNUserNotificationCenter.workName("daily"), workManager), ["ENQUEUED"])
        let queued = await UNUserNotificationCenter.queuedNotificationIdentifiers(workManager)
        XCTAssertEqual(queued, ["daily"])

        UNUserNotificationCenter.removePendingRequests(identifiers: ["daily"], context: context)
        XCTAssertEqual(workManager.getWorkInfoById(unrelated.id).get()?.state, WorkInfo.State.ENQUEUED)
        let queuedAfterRemoval = await UNUserNotificationCenter.queuedNotificationIdentifiers(workManager)
        XCTAssertTrue(queuedAfterRemoval.isEmpty)
        XCTAssertEqual(savedDate("daily"), Int64(0))
        #endif
    }

    func testRequestReplacesDuplicatesOfEarlierVersions() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        // Earlier versions enqueued one request per call, tagged with the bare identifier.
        for _ in 0..<2 {
            workManager.enqueue(OneTimeWorkRequestBuilder<NotificationWorker>().setInitialDelay(1, TimeUnit.DAYS).addTag("reminder").build()).result.get()
        }
        let queued = await UNUserNotificationCenter.queuedNotificationIdentifiers(workManager)
        XCTAssertEqual(queued, ["reminder"])

        // What `add` does: enqueue the request, then sweep the earlier versions' work for its identifier.
        enqueue("reminder", inDays: 1)
        await UNUserNotificationCenter.cancelWorkOfEarlierVersions(identifiers: ["reminder"], context: context)

        XCTAssertEqual(states(tag: "reminder", workManager), ["CANCELLED", "CANCELLED"])
        XCTAssertEqual(states(tag: UNUserNotificationCenter.workName("reminder"), workManager), ["ENQUEUED"])
        #endif
    }

    func testImmediateRequestReplacesTheScheduledDate() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        enqueue("reminder", inDays: 1)
        XCTAssertGreaterThan(savedDate("reminder"), Int64(System.currentTimeMillis()))

        enqueue("reminder", inDays: nil)

        XCTAssertLessThanOrEqual(savedDate("reminder"), Int64(System.currentTimeMillis()))
        // The request a day out is gone; only the immediate one remains.
        let workInfos = workManager.getWorkInfosByTag(UNUserNotificationCenter.workName("reminder")).get()
        XCTAssertEqual(workInfos.size, 1)
        XCTAssertEqual((workInfos.get(0) as! WorkInfo).initialDelayMillis, Int64(0))
        #endif
    }

    func testAttachmentOptionsAsOnIOS() throws {
        #if !SKIP
        throw XCTSkip("UserNotifications' own attachments on Apple platforms")
        #else
        let image = try UNNotificationAttachment(identifier: "clear", url: URL(fileURLWithPath: "/tmp/a.JPG"), options: [UNNotificationAttachmentOptionsThumbnailHiddenKey: true])
        XCTAssertEqual(image.type, "public.image")
        XCTAssertTrue(image.hidesThumbnail)
        let document = try UNNotificationAttachment(identifier: "doc", url: URL(fileURLWithPath: "/tmp/a.pdf"), options: nil)
        XCTAssertEqual(document.type, "public.data")
        XCTAssertFalse(document.hidesThumbnail)
        #endif
    }

    func testDueRequestPostsAtOnceAndReplacesItsWork() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let workManager = workManager()
        enqueue("reminder", inDays: 1)

        UNUserNotificationCenter.postRequest(identifier: "reminder", data: Data.Builder().putString("title", "Now").putInt("id", 42).build(), context: context)

        XCTAssertEqual(states(tag: UNUserNotificationCenter.workName("reminder"), workManager), ["CANCELLED"])
        XCTAssertLessThanOrEqual(savedDate("reminder"), Int64(System.currentTimeMillis()))
        let posted = try XCTUnwrap(activeNotification(id: 42))
        XCTAssertEqual(posted.extras.getString(android.app.Notification.EXTRA_TITLE), "Now")
        XCTAssertTrue(posted.extras.getBoolean(android.app.Notification.EXTRA_SHOW_WHEN))
        #endif
    }

    func testImageAttachmentsAreTheLargeIconAndExpandedPicture() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        _ = workManager()
        let thumbnail = imageFile("thumbnail.png")
        let picture = imageFile("picture.png")

        NotificationWorker.post(Data.Builder().putInt("id", 43).putString(NotificationWorker.largeIconKey, thumbnail.absoluteString).putString(NotificationWorker.bigPictureKey, picture.absoluteString).build(), context: context)
        let posted = try XCTUnwrap(activeNotification(id: 43))
        XCTAssertNotNil(posted.getLargeIcon())
        XCTAssertTrue(posted.extras.containsKey(android.app.Notification.EXTRA_PICTURE))

        NotificationWorker.post(Data.Builder().putInt("id", 44).build(), context: context)
        let plain = try XCTUnwrap(activeNotification(id: 44))
        XCTAssertNil(plain.getLargeIcon())
        XCTAssertFalse(plain.extras.containsKey(android.app.Notification.EXTRA_PICTURE))
        #endif
    }

    func testCategoryActionsBecomeButtons() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        _ = workManager()
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: "mature", actions: [
            UNNotificationAction(identifier: "show", title: "Show", options: [.authenticationRequired]),
            UNNotificationAction(identifier: "delete", title: "Delete", options: [.destructive]),
        ], intentIdentifiers: [])])

        NotificationWorker.post(Data.Builder().putInt("id", 45).putString(NotificationWorker.categoryKey, "mature").build(), context: context)
        let posted = try XCTUnwrap(activeNotification(id: 45))
        XCTAssertEqual(actionTitles(posted), "Show, Delete")
        XCTAssertTrue(posted.actions[0].isAuthenticationRequired())
        XCTAssertFalse(posted.actions[1].isAuthenticationRequired())

        NotificationWorker.post(Data.Builder().putInt("id", 46).putString(NotificationWorker.categoryKey, "unknown").build(), context: context)
        XCTAssertEqual(actionTitles(try XCTUnwrap(activeNotification(id: 46))), "")
        #endif
    }

    func testThreadStacksUnderASilentSummary() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        _ = workManager()
        NotificationWorker.post(threadData("stack.1", title: "First"), context: context)
        NotificationWorker.post(threadData("stack.2", title: "Second"), context: context)

        XCTAssertEqual(try XCTUnwrap(activeNotification(id: "stack.1".hashValue)).getGroup(), "thread")
        let summary = try XCTUnwrap(activeNotification(id: NotificationWorker.summaryID(thread: "thread")))
        XCTAssertEqual(summary.getGroup(), "thread")
        XCTAssertTrue((summary.flags & android.app.Notification.FLAG_GROUP_SUMMARY) != 0)
        XCTAssertFalse((summary.flags & android.app.Notification.FLAG_AUTO_CANCEL) != 0)
        XCTAssertTrue((summary.flags & android.app.Notification.FLAG_ONLY_ALERT_ONCE) != 0)
        XCTAssertEqual(summary.getGroupAlertBehavior(), android.app.Notification.GROUP_ALERT_CHILDREN)
        XCTAssertEqual(summary.extras.getCharSequence(android.app.Notification.EXTRA_TITLE)?.toString(), "Second")
        XCTAssertNil(summary.getLargeIcon())
        #endif
    }

    func testPassiveReplacementLeavesTheSummaryAlone() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        _ = workManager()
        NotificationWorker.post(threadData("replace.1", title: "First"), context: context)
        NotificationWorker.post(threadData("replace.2", title: "Second"), context: context)
        NotificationWorker.post(threadData("replace.1", title: "Revealed", passive: true), context: context)
        let summary = try XCTUnwrap(activeNotification(id: NotificationWorker.summaryID(thread: "thread")))
        XCTAssertEqual(summary.extras.getCharSequence(android.app.Notification.EXTRA_TITLE)?.toString(), "Second")
        #endif
    }

    func testThreadSurvivesTheResponse() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let response = NotificationWorker.response(to: threadData("respond.1", title: "First"), actionIdentifier: UNNotificationDefaultActionIdentifier, postedMillis: Int64(0))
        XCTAssertEqual(response.notification.request.content.threadIdentifier, "thread")
        XCTAssertEqual(response.notification.request.content.userInfo.count, 0)
        #endif
    }

    func testSummaryGoesWithItsLastChild() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        _ = workManager()
        NotificationWorker.post(threadData("last.1", title: "First"), context: context)
        NotificationWorker.post(threadData("last.2", title: "Second"), context: context)
        let summaryID = NotificationWorker.summaryID(thread: "thread")

        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["last.1"])
        XCTAssertNil(activeNotification(id: "last.1".hashValue))
        XCTAssertNotNil(activeNotification(id: summaryID))

        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["last.2"])
        XCTAssertNil(activeNotification(id: summaryID))

        // A tap's notification is already auto-cancelled when its response arrives.
        NotificationWorker.post(threadData("last.3", title: "Third"), context: context)
        let manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as! android.app.NotificationManager
        manager.cancel("last.3".hashValue)
        XCTAssertNotNil(activeNotification(id: summaryID))
        NotificationWorker.cancel(ids: ["last.3".hashValue], context: context)
        XCTAssertNil(activeNotification(id: summaryID))
        #endif
    }

    func testPassiveInterruptionLevelPostsSilently() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        _ = workManager()
        NotificationWorker.post(Data.Builder().putInt("id", 47).putInt(UNUserNotificationCenter.interruptionLevelKey, UNNotificationInterruptionLevel.passive.rawValue).build(), context: context)
        NotificationWorker.post(Data.Builder().putInt("id", 48).build(), context: context)
        // NotificationCompat files a silent notification under its own group.
        XCTAssertEqual(try XCTUnwrap(activeNotification(id: 47)).getGroup(), "silent")
        XCTAssertNil(try XCTUnwrap(activeNotification(id: 48)).getGroup())

        // Replacing one still showing, it keeps its time and group, and doesn't alert again.
        let original = try XCTUnwrap(activeNotification(id: 48))
        java.lang.Thread.sleep(Int64(20))
        NotificationWorker.post(Data.Builder().putInt("id", 48).putInt(UNUserNotificationCenter.interruptionLevelKey, UNNotificationInterruptionLevel.passive.rawValue).build(), context: context)
        let replaced = try XCTUnwrap(activeNotification(id: 48))
        XCTAssertEqual(postedTime(replaced), postedTime(original))
        XCTAssertNil(replaced.getGroup())
        XCTAssertTrue((replaced.flags & android.app.Notification.FLAG_ONLY_ALERT_ONCE) != 0)
        XCTAssertEqual(replaced.getChannelId(), original.getChannelId())
        #endif
    }

    func testButtonHandsItsResponseToTheDelegate() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        _ = workManager()
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: "mature", actions: [UNNotificationAction(identifier: "show", title: "Show")], intentIdentifiers: [])])
        let delegate = RecordingDelegate()
        let center = UNUserNotificationCenter.current()
        let previousDelegate = center.delegate
        center.delegate = delegate
        defer { center.delegate = previousDelegate }

        NotificationWorker.post(Data.Builder()
            .putInt("id", 49)
            .putString(NotificationWorker.identifierKey, "submission.1")
            .putString("title", "Moonlit Fox")
            .putString("body", "By Kiyari")
            .putString(NotificationWorker.categoryKey, "mature")
            .putString("link", "https://example.com/view/1/")
            .build(), context: context)
        try XCTUnwrap(activeNotification(id: 49)).actions[0].actionIntent.send()
        for _ in 0..<100 where delegate.response == nil {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            java.lang.Thread.sleep(Int64(20))
        }

        let response = try XCTUnwrap(delegate.response)
        XCTAssertEqual(response.actionIdentifier, "show")
        XCTAssertEqual(response.notification.request.identifier, "submission.1")
        XCTAssertEqual(response.notification.request.content.title, "Moonlit Fox")
        XCTAssertEqual(response.notification.request.content.body, "By Kiyari")
        XCTAssertEqual(response.notification.request.content.categoryIdentifier, "mature")
        XCTAssertEqual(response.notification.request.content.userInfo["link"] as? String, "https://example.com/view/1/")
        XCTAssertEqual(response.notification.request.content.userInfo.count, 1)
        // As on iOS, the notification goes once the action is handled.
        for _ in 0..<100 where activeNotification(id: 49) != nil {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            java.lang.Thread.sleep(Int64(20))
        }
        XCTAssertNil(activeNotification(id: 49))
        #endif
    }

    func testCustomDismissActionReportsTheDismissal() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        _ = workManager()
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "reminder", actions: [], intentIdentifiers: [], options: [.customDismissAction]),
            UNNotificationCategory(identifier: "plain", actions: [], intentIdentifiers: []),
        ])
        NotificationWorker.post(Data.Builder().putInt("id", 50).putString(NotificationWorker.categoryKey, "reminder").build(), context: context)
        NotificationWorker.post(Data.Builder().putInt("id", 51).putString(NotificationWorker.categoryKey, "plain").build(), context: context)
        XCTAssertNotNil(try XCTUnwrap(activeNotification(id: 50)).deleteIntent)
        XCTAssertNil(try XCTUnwrap(activeNotification(id: 51)).deleteIntent)
        #endif
    }

    func testTapResponseCarriesTheRequestsContent() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let thumbnail = imageFile("tap-thumbnail.png")
        let data = Data.Builder()
            .putString(NotificationWorker.identifierKey, "submission.2")
            .putString("title", "Moonlit Fox")
            .putString(NotificationWorker.largeIconKey, thumbnail.absoluteString)
            .putString(NotificationWorker.largeIconIdentifierKey, "blurred")
            .putString("link", "https://example.com/view/2/")
            .build()
        let response = NotificationWorker.response(to: data, actionIdentifier: UNNotificationDefaultActionIdentifier, postedMillis: Int64(1_700_000_000_000))
        XCTAssertEqual(response.notification.request.content.title, "Moonlit Fox")
        XCTAssertEqual(response.notification.request.content.attachments.map(\.identifier), ["blurred"])
        XCTAssertEqual(response.notification.request.content.attachments[0].url, thumbnail)
        XCTAssertEqual(response.notification.request.content.userInfo.count, 1)
        XCTAssertEqual(response.notification.date, Date(timeIntervalSince1970: 1_700_000_000))
        #endif
    }

    func testCategoriesAreSaved() async throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: "mature", actions: [UNNotificationAction(identifier: "show", title: "Show", options: [.authenticationRequired])], intentIdentifiers: ["INSendMessageIntent"], options: [.hiddenPreviewsShowTitle])])
        let categories = await UNUserNotificationCenter.current().notificationCategories()
        let category = try XCTUnwrap(categories.first)
        XCTAssertEqual(categories.count, 1)
        XCTAssertEqual(category.identifier, "mature")
        XCTAssertEqual(category.options.rawValue, UNNotificationCategoryOptions.hiddenPreviewsShowTitle.rawValue)
        XCTAssertEqual(category.actions.map(\.identifier), ["show"])
        XCTAssertEqual(category.actions[0].options.rawValue, UNNotificationActionOptions.authenticationRequired.rawValue)
        XCTAssertEqual(category.intentIdentifiers.count, 1)
        XCTAssertEqual(category.intentIdentifiers.first, "INSendMessageIntent")
        #endif
    }

    func testAttachmentCopyOutlivesTheOriginal() throws {
        #if !SKIP
        throw XCTSkip("Notification requests are WorkManager work on Android")
        #else
        let original = imageFile("original.png")
        let store = UNUserNotificationCenter.newAttachmentStore(id: 46, context: context)
        let copy = UNUserNotificationCenter.store(original, as: "big_picture", in: store)
        java.io.File(original.path).delete()

        XCTAssertNotEqual(copy, original)
        XCTAssertTrue(java.io.File(copy.path).exists())
        XCTAssertEqual(UNUserNotificationCenter.store(original, as: "big_picture", in: nil), original)
        #endif
    }

    #if SKIP
    private func threadData(_ identifier: String, title: String, passive: Bool = false) -> Data {
        return Data.Builder()
            .putInt("id", identifier.hashValue)
            .putString(NotificationWorker.identifierKey, identifier)
            .putString("title", title)
            .putString(NotificationWorker.threadIdentifierKey, "thread")
            .putInt(UNUserNotificationCenter.interruptionLevelKey, (passive ? UNNotificationInterruptionLevel.passive : UNNotificationInterruptionLevel.active).rawValue)
            .build()
    }

    private func postedTime(_ notification: android.app.Notification) -> Int64 {
        // SKIP REPLACE: return notification.`when`
        return 0
    }

    private func actionTitles(_ notification: android.app.Notification) -> String {
        // SKIP REPLACE: return notification.actions.orEmpty().joinToString { it.title.toString() }
        return ""
    }

    private func activeNotification(id: Int) -> android.app.Notification? {
        let manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as! android.app.NotificationManager
        return manager.activeNotifications.firstOrNull { $0.id == id }?.notification
    }

    private func imageFile(_ name: String) -> URL {
        let file = java.io.File(context.cacheDir, name)
        let bitmap = android.graphics.Bitmap.createBitmap(8, 8, android.graphics.Bitmap.Config.ARGB_8888)
        let stream = java.io.FileOutputStream(file)
        bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, stream)
        stream.close()
        return URL(fileURLWithPath: file.absolutePath)
    }
    #endif
}

#if SKIP
final class RecordingDelegate: UNUserNotificationCenterDelegate {
    var response: UNNotificationResponse?

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive notification: UNNotificationResponse) async {
        response = notification
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        return []
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
    }
}

final class PresentingDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        return [.banner]
    }
}

final class DirectExecutor: java.util.concurrent.Executor {
    override func execute(command: java.lang.Runnable) {
        command.run()
    }
}

public final class UnrelatedWorker: Worker {
    public init(context: Context, params: WorkerParameters) {
        super.init(context, params)
    }

    public override func doWork() -> ListenableWorker.Result {
        return ListenableWorker.Result.success()
    }
}
#endif
