// Copyright 2023–2026 Skip
#if !SKIP_BRIDGE
import Foundation
#if SKIP
import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.IconCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.Worker
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.ListenableWorker
import androidx.work.OneTimeWorkRequestBuilder
import com.google.common.util.concurrent.ListenableFuture
import java.util.HashSet
import java.util.concurrent.TimeUnit
import kotlin.random.Random
import kotlinx.coroutines.flow.first
#endif

// SKIP @bridge
public final class UNUserNotificationCenter {
    private static let shared = UNUserNotificationCenter()

    private init() {
    }

    // SKIP @bridge
    public static func current() -> UNUserNotificationCenter {
        return shared
    }

    // SKIP @bridge
    public func notificationSettings() async -> UNNotificationSettings {
        #if SKIP
        // The application context, not the activity: a background worker asks too, and has none.
        let context = ProcessInfo.processInfo.androidContext
        let status: UNAuthorizationStatus
        if NotificationManagerCompat.from(context).areNotificationsEnabled() {
            status = .authorized
        } else if Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || UserDefaults.standard.bool(forKey: "UNNotificationPermissionDenied") {
            // Before API 33 there is no permission to ask for: notifications were turned off in Settings.
            status = .denied
        } else {
            status = .notDetermined
        }
        return UNNotificationSettings(authorizationStatus: status)
        #else
        fatalError()
        #endif
    }

    @available(*, unavailable)
    public func setBadgeCount(_ count: Int) async throws {
    }

    public func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        #if SKIP
        guard Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU else {
            return true
        }
        let defaults = UserDefaults.standard
        if ContextCompat.checkSelfPermission(ProcessInfo.processInfo.androidContext, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED {
            defaults.removeObject(forKey: "UNNotificationPermissionDenied")
            return true
        }
        // Only an activity can show the permission prompt. Without one nothing was asked, so no answer is recorded.
        guard UIApplication.shared.androidActivity != nil else {
            return false
        }
        let granted = UIApplication.shared.requestPermission(Manifest.permission.POST_NOTIFICATIONS)
        if granted {
            defaults.removeObject(forKey: "UNNotificationPermissionDenied")
        } else {
            defaults.set(true, forKey: "UNNotificationPermissionDenied")
        }
        return granted
        #else
        fatalError()
        #endif
    }

    // SKIP @bridge
    public func requestAuthorization(bridgedOptions: Int) async throws -> Bool {
        return try await requestAuthorization(options: UNAuthorizationOptions(rawValue: bridgedOptions))
    }

    // SKIP @bridge
    public var delegate: (any UNUserNotificationCenterDelegate)? {
        didSet {
            #if SKIP
            deliverPendingResponse()
            #endif
        }
    }

    @available(*, unavailable)
    public var supportsContentExtensions: Bool {
        fatalError()
    }

    // SKIP @bridge
    public func add(_ request: UNNotificationRequest) async throws {
        #if SKIP
        // Scheduling does not require a delegate. On iOS, willPresent runs only when a
        // notification fires while the app is in the foreground. Gating enqueue on it
        // drops every request from an app that never set a delegate, and drops
        // background notifications whose presentation options are empty.
        let context = ProcessInfo.processInfo.androidContext

        // Build the data which should be displayed in the notification.
        let dataBuilder = Data.Builder()
            .putString("title", request.content.title)
            .putString("body", request.content.body)
            .putInt("id", request.identifier.hashValue)
            .putString(NotificationWorker.identifierKey, request.identifier)
            .putString(NotificationWorker.categoryKey, request.content.categoryIdentifier)
            .putString(NotificationWorker.threadIdentifierKey, request.content.threadIdentifier)
        let messageIntent = request.content.messageIntent
        let sender = messageIntent?.sender
        let senderImageURL = sender?.image?.url

        // A visible image is the thumbnail beside the text, and a hidden one shows only when expanded:
        // a small image such as an avatar must not be blown up into the expanded picture.
        let images = request.content.attachments.filter { $0.type == "public.image" }
        let thumbnail = images.first(where: { !$0.hidesThumbnail })
        let picture = images.first(where: { $0.hidesThumbnail })

        // Get the next trigger date (if any).
        let nextDate = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ??
                       (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
        let postsNow = request.trigger?.repeats != true && (nextDate == nil || nextDate!.currentTimeMillis - System.currentTimeMillis() <= UNUserNotificationCenter.immediateDelayMillis)

        // A post now reads the files before returning; a later one reads copies, as iOS moves the files into its store.
        // A conversation is read again later, by SystemUI and a response re-posting it, so it keeps copies too.
        var storedAttachments: java.io.File? = nil
        if (!images.isEmpty && (!postsNow || sender != nil)) || senderImageURL != nil {
            await pruneAttachmentStores(context: context)
            storedAttachments = UNUserNotificationCenter.newAttachmentStore(id: request.identifier.hashValue, context: context)
        }
        if let messageIntent, let sender {
            dataBuilder.putString(NotificationWorker.senderNameKey, sender.displayName)
            dataBuilder.putString(NotificationWorker.senderIdentifierKey, sender.customIdentifier)
            if let senderImageURL {
                dataBuilder.putString(NotificationWorker.senderImageKey, UNUserNotificationCenter.store(senderImageURL, as: "sender_image", in: storedAttachments).absoluteString)
            }
            dataBuilder.putString(NotificationWorker.conversationIdentifierKey, messageIntent.conversationIdentifier)
        }
        let thumbnailURL = thumbnail.map { UNUserNotificationCenter.store($0.url, as: "large_icon", in: storedAttachments) }
        if let thumbnail, let thumbnailURL {
            dataBuilder.putString(NotificationWorker.largeIconKey, thumbnailURL.absoluteString)
            dataBuilder.putString(NotificationWorker.largeIconIdentifierKey, thumbnail.identifier)
        }
        if let picture {
            let pictureURL = picture.url == thumbnail?.url ? thumbnailURL! : UNUserNotificationCenter.store(picture.url, as: "big_picture", in: storedAttachments)
            dataBuilder.putString(NotificationWorker.bigPictureKey, pictureURL.absoluteString)
            dataBuilder.putString(NotificationWorker.bigPictureIdentifierKey, picture.identifier)
        }

        for (key, value) in request.content.userInfo {
            if let s = value as? String {
                dataBuilder.putString(key.toString(), s)
            } else if let b = value as? Bool {
                dataBuilder.putBoolean(key.toString(), b)
            } else if let i = value as? Int {
                dataBuilder.putInt(key.toString(), i)
            } else if let d = value as? Double {
                dataBuilder.putDouble(key.toString(), d)
            } else {
                dataBuilder.putString(key.toString(), value.toString())
            }
        }
        UNUserNotificationCenter.putRequestFields(of: request, into: dataBuilder)

        if postsNow {
            // Posted before returning, as WorkManager can run jobs out of order: serial adds stay in order in the shade,
            // and the attachments are read while their files still exist.
            UNUserNotificationCenter.postRequest(identifier: request.identifier, data: dataBuilder.build(), context: context)
        } else {
            let generation = java.util.UUID.randomUUID().toString()
            let operation = UNUserNotificationCenter.enqueueRequest(identifier: request.identifier, data: dataBuilder.build(), date: nextDate, context: context, generation: generation)
            // Returning once the work is queued lets a later pendingNotificationRequests() list the request.
            try await UNUserNotificationCenter.queued(operation.result, identifier: request.identifier, generation: generation, context: context)
        }

        await UNUserNotificationCenter.cancelWorkOfEarlierVersions(identifiers: [request.identifier], context: context)

        await UNUserNotificationCenter.cancelWorkOfEarlierVersions(identifiers: [request.identifier], context: context)
        #endif
    }

    // SKIP @bridge
    public func pendingNotificationRequests() async -> [Any /* UNNotificationRequest */] {
        #if SKIP
        // The queued work is what will fire. A saved date can say otherwise: WorkManager can run a request after its date.
        let context = ProcessInfo.processInfo.androidContext

        // SKIP NOWARN
        return await UNUserNotificationCenter.queuedNotificationIdentifiers(WorkManager.getInstance(context)).compactMap {
            UNUserNotificationCenter.pendingRequest(identifier: $0, context: context)
        }
        #else
        fatalError()
        #endif
    }

    // SKIP @bridge
    public func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        #if SKIP
        UNUserNotificationCenter.removePendingRequests(identifiers: identifiers, context: ProcessInfo.processInfo.androidContext)
        #else
        fatalError()
        #endif
    }

    // SKIP @bridge
    public func removeAllPendingNotificationRequests() {
        #if SKIP
        UNUserNotificationCenter.removeAllPendingRequests(identifiers: getAllNotificationRequests().map { $0.id }, context: ProcessInfo.processInfo.androidContext)
        #else
        fatalError()
        #endif
    }

    // SKIP @bridge
    public func deliveredNotifications() async -> [Any /* UNNotification */] {
        #if SKIP
        return getDeliveredNotifications()
        #else
        fatalError()
        #endif
    }

    // SKIP @bridge
    public func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {
        #if SKIP
        let context = ProcessInfo.processInfo.androidContext

        // Get all notification identifiers from the shared preferences.
        let preferences = context.getSharedPreferences(UNUserNotificationCenter.preferencesName, Context.MODE_PRIVATE)
        let editor = preferences.edit()
        let ids = HashSet<String>(preferences.getStringSet("ids", HashSet<String>()) ?? HashSet<String>())
        
        // Cancel all delivered notifications.
        var delivered: [Int] = []
        let now = System.currentTimeMillis()
        for identifier in identifiers {
            // A removed notification's tap is no longer a response.
            editor.remove(UNUserNotificationCenter.responseTokenKey(identifier))
            // A repeating request has posted its earlier occurrences while its date is already the next one.
            delivered.append(identifier.hashValue)
            let triggerTime = preferences.getLong("date_" + identifier, 0)
            if triggerTime < now {
                ids.remove(identifier)
                editor.remove("date_" + identifier)
            }
        }
        NotificationWorker.cancel(ids: delivered, context: context)
        
        // Update the notification identifiers in the shared preferences.
        editor.putStringSet("ids", ids)
        editor.apply()
        #else
        fatalError()
        #endif
    }

    // SKIP @bridge
    public func removeAllDeliveredNotifications() {
        #if SKIP
        let deliveredNotifications = getDeliveredNotifications()
        let identifiers = deliveredNotifications.compactMap { ($0 as? UNNotification)?.request.identifier }
        removeDeliveredNotifications(withIdentifiers: identifiers)
        #else
        fatalError()
        #endif
    }

    /// The categories are saved, as iOS keeps them, so a process that only posts or answers a button finds them.
    public func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        #if SKIP
        UNUserNotificationCenter.saveCategories(Array(categories), context: ProcessInfo.processInfo.androidContext)
        #endif
    }

    // SKIP @bridge
    public func setNotificationCategories(bridgedCategories: [UNNotificationCategory]) {
        setNotificationCategories(Set(bridgedCategories))
    }

    public func notificationCategories() async -> Set<UNNotificationCategory> {
        #if SKIP
        return Set(UNUserNotificationCenter.loadCategories(context: ProcessInfo.processInfo.androidContext))
        #else
        fatalError()
        #endif
    }

    // SKIP @bridge
    public func bridgedNotificationCategories() async -> [UNNotificationCategory] {
        return Array(await notificationCategories())
    }

    #if SKIP
    /// The tag WorkManager gives every notification's work: its worker's class name.
    private static let notificationWorkTag: String = NotificationWorker.self.java.name
    private static let workNamePrefix = "__skip_usernotifications."

    /// The unique work name of the request with `identifier`, which is also its work's tag.
    static func workName(_ identifier: String) -> String {
        return workNamePrefix + identifier
    }

    /// The prefix of the work data keys that only SkipUI reads: none of them reach a tap's `userInfo`.
    static let requestKeyPrefix = "skip.ui.request."
    static let triggerKey = requestKeyPrefix + "trigger"
    static let intervalTrigger = "interval"
    static let calendarTrigger = "calendar"
    static let repeatsKey = requestKeyPrefix + "repeats"
    static let intervalKey = requestKeyPrefix + "interval"
    static let calendarComponentKeyPrefix = requestKeyPrefix + "calendar."
    static let timeZoneKey = requestKeyPrefix + "timeZone"
    /// The time the work is due, in milliseconds.
    static let fireDateKey = requestKeyPrefix + "fireDate"
    /// Names the request each `add` makes, so an occurrence that runs after its request was removed or replaced
    /// schedules no next one.
    static let generationKey = requestKeyPrefix + "generation"
    static let interruptionLevelKey = requestKeyPrefix + "interruptionLevel"
    static let silentKey = requestKeyPrefix + "silent"

    static let preferencesName = "__skip_usernotifications"
    /// The work data of each scheduled request by identifier, from which the request is listed, repeated and re-armed.
    private static let requestsPreferencesName = "__skip_usernotifications_requests"
    private static let earlierVersionsSweptKey = "earlier_versions_swept"

    /// Held while a request's saved data and its work change together, so WorkManager applies the operations in
    /// the order the saved data records them.
    private static let requestLock = java.util.concurrent.locks.ReentrantLock()

    /// The date of the delivered notification each pending `add` replaced in the saved list, by the add's
    /// generation, so a failed add can list that notification again. Guarded by `requestLock`.
    private static var replacedDeliveryDates: [String: Int64] = [:]

    /// Writes what NotificationWorker needs beyond the content: the trigger, which it repeats and from which the
    /// request is listed and re-armed, and how the notification interrupts.
    static func putRequestFields(of request: UNNotificationRequest, into builder: Data.Builder) {
        builder.putInt(interruptionLevelKey, request.content.interruptionLevel.rawValue)
        if request.content.sound == nil {
            builder.putBoolean(silentKey, true)
        }
        if let trigger = request.trigger as? UNTimeIntervalNotificationTrigger {
            builder.putString(triggerKey, intervalTrigger)
            builder.putDouble(intervalKey, trigger.timeInterval)
            builder.putBoolean(repeatsKey, trigger.repeats)
        } else if let trigger = request.trigger as? UNCalendarNotificationTrigger, let components = trigger.dateComponents as? DateComponents {
            builder.putString(triggerKey, calendarTrigger)
            builder.putBoolean(repeatsKey, trigger.repeats)
            for (name, value) in UNCalendarNotificationTrigger.componentValues(of: components) {
                builder.putInt(calendarComponentKeyPrefix + name, value)
            }
            if let timeZone = components.timeZone {
                builder.putString(timeZoneKey, timeZone.identifier)
            }
        }
    }

    /// Enqueues the notification work for `identifier`, replacing the identifier's earlier request as iOS
    /// does, and saves the request as `generation` with when it is due: `date`, or now for a request with no
    /// trigger. Returns as soon as the work is handed to WorkManager, with the operation that completes once it
    /// is queued.
    @discardableResult static func enqueueRequest(identifier: String, data: Data, date: Date?, context: Context, generation: String = java.util.UUID.randomUUID().toString()) -> androidx.work.Operation {
        requestLock.lock()
        defer { requestLock.unlock() }
        // The saved list holds one date per identifier, so saving this request drops the identifier's delivered
        // notification from it until a failed enqueue puts it back.
        let preferences = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
        let savedDate = preferences.getLong("date_" + identifier, 0)
        if savedDate > 0 && savedDate <= System.currentTimeMillis() && preferences.getStringSet("ids", HashSet<String>())?.contains(identifier) == true {
            replacedDeliveryDates[generation] = savedDate
        }
        return enqueue(identifier: identifier, data: data, generation: generation, date: date, context: context)
    }

    /// Enqueues and saves a request; the caller holds `requestLock`.
    @discardableResult private static func enqueue(identifier: String, data: Data, generation: String, date: Date?, context: Context) -> androidx.work.Operation {
        let now = System.currentTimeMillis()
        let fireMillis = date?.currentTimeMillis ?? now
        let workData = Data.Builder()
            .putAll(data)
            .putString(generationKey, generation)
            .putLong(fireDateKey, fireMillis)
            .build()
        let workRequest = OneTimeWorkRequestBuilder<NotificationWorker>()
            .setInitialDelay(max(0, fireMillis - now), TimeUnit.MILLISECONDS)
            .setInputData(workData)
            .addTag(workName(identifier))
            .build()
        saveRequest(identifier: identifier, data: workData, fireMillis: fireMillis, context: context)
        // Unique work replaces the work enqueued under its name.
        return WorkManager.getInstance(context).enqueueUniqueWork(workName(identifier), ExistingWorkPolicy.REPLACE, workRequest)
    }

    /// Suspends until WorkManager has queued the request that `enqueueRequest` saved as `generation`, whose
    /// operation's result is `result`. When the enqueue failed, throws its error, having forgotten the request and
    /// cancelled the work under its name, so the request is absent as after a failed add on iOS, while a delivered
    /// notification it would have replaced stays listed and removable.
    static func queued(_ result: ListenableFuture<androidx.work.Operation.State.SUCCESS>, identifier: String, generation: String, context: Context) async throws {
        do {
            try await applied(result)
        } catch {
            forgetUnqueuedRequest(identifier: identifier, generation: generation, context: context)
            throw error
        }
        requestLock.lock()
        defer { requestLock.unlock() }
        replacedDeliveryDates.removeValue(forKey: generation)
    }

    /// Suspends until the operation whose result is `result` has been applied, and throws the error it failed
    /// with; nothing waits on a thread.
    static func applied(_ result: ListenableFuture<androidx.work.Operation.State.SUCCESS>) async throws {
        kotlin.coroutines.suspendCoroutine<Unit> { continuation in
            // The listener also runs when the operation fails. It runs once the future is done, so get() returns or
            // throws at once, wrapping the operation's error in an ExecutionException.
            result.addListener({
                let thrown = kotlin.runCatching { result.get() }.exceptionOrNull()
                if thrown == nil {
                    continuation.resumeWith(kotlin.Result.success(Unit))
                } else {
                    let cause = (thrown as? java.util.concurrent.ExecutionException)?.cause ?? thrown!
                    continuation.resumeWith(kotlin.Result.failure(cause))
                }
            }, { $0.run() })
        }
    }

    /// Forgets the request saved as `generation`, whose work WorkManager did not queue, and cancels the work under
    /// its name: an earlier request's work outlives a failed replacement, while its saved data does not. The
    /// delivered notification the request replaced in the saved list is listed again with its date. A request
    /// removed or replaced since is left as it is.
    private static func forgetUnqueuedRequest(identifier: String, generation: String, context: Context) {
        requestLock.lock()
        defer { requestLock.unlock() }
        let replacedDeliveryDate = replacedDeliveryDates.removeValue(forKey: generation)
        guard savedRequestData(identifier: identifier, context: context)?.getString(generationKey) == generation else {
            return
        }
        WorkManager.getInstance(context).cancelUniqueWork(workName(identifier))
        let preferences = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
        let ids = HashSet<String>(preferences.getStringSet("ids", HashSet<String>()) ?? HashSet<String>())
        let editor = preferences.edit()
        if let replacedDeliveryDate {
            ids.add(identifier)
            editor.putLong("date_" + identifier, replacedDeliveryDate)
        } else {
            ids.remove(identifier)
            editor.remove("date_" + identifier)
        }
        editor.putStringSet("ids", ids).apply()
        requestRecords(context).edit().remove(identifier).apply()
    }

    /// Called by NotificationWorker once it has run a request's occurrence: enqueues the request's next
    /// occurrence when it repeats, and otherwise drops its saved data. A request removed or replaced while this
    /// occurrence ran gets no next occurrence.
    static func scheduleNextOccurrence(of data: Data, context: Context) {
        guard let identifier = data.getString(NotificationWorker.identifierKey), let generation = data.getString(generationKey) else {
            return
        }
        requestLock.lock()
        defer { requestLock.unlock() }
        guard savedRequestData(identifier: identifier, context: context)?.getString(generationKey) == generation else {
            return
        }
        guard data.getBoolean(repeatsKey, false), let next = nextOccurrence(of: data, after: Date(), in: TimeZone.current) else {
            requestRecords(context).edit().remove(identifier).apply()
            return
        }
        enqueue(identifier: identifier, data: data, generation: generation, date: next, context: context)
    }

    /// The occurrence of a repeating request that follows both `date` and the occurrence its work was due at. A
    /// calendar trigger's occurrence is its components' next wall-clock time in `timeZone`, unless the components
    /// name their own zone.
    static func nextOccurrence(of data: Data, after date: Date, in timeZone: TimeZone) -> Date? {
        let due = Date(timeIntervalSince1970: Double(data.getLong(fireDateKey, Int64(0))) / 1000.0)
        let start = due > date ? due : date
        let trigger = data.getString(triggerKey)
        if trigger == calendarTrigger {
            return UNCalendarNotificationTrigger.nextDate(matching: calendarComponents(from: data), after: start, in: timeZone)
        } else if trigger == intervalTrigger {
            let interval = data.getDouble(intervalKey, 0.0)
            guard interval > 0.0 else {
                return nil
            }
            let periods = Int(start.timeIntervalSince(due) / interval) + 1
            return due.addingTimeInterval(Double(periods) * interval)
        }
        return nil
    }

    /// The calendar trigger's components that `putRequestFields` saved in `data`.
    static func calendarComponents(from data: Data) -> DateComponents {
        let values = data.keyValueMap
        var components: [String: Int] = [:]
        for name in UNCalendarNotificationTrigger.componentNames {
            if let value = values[calendarComponentKeyPrefix + name] as? Int {
                components[name] = value
            }
        }
        return UNCalendarNotificationTrigger.dateComponents(values: components, timeZoneIdentifier: data.getString(timeZoneKey))
    }

    /// Enqueues each queued calendar request that is still ahead for its next occurrence in `timeZone`: on iOS a
    /// calendar trigger stays at its components' wall-clock time when the device's zone or clock changes, while
    /// queued work runs after the delay it was enqueued with, counted in elapsed time.
    static func rearmCalendarRequests(in timeZone: TimeZone, context: Context) async {
        // SKIP NOWARN
        let queued = await queuedNotificationIdentifiers(WorkManager.getInstance(context))
        requestLock.lock()
        defer { requestLock.unlock() }
        let now = Date()
        for identifier in queued {
            guard let data = savedRequestData(identifier: identifier, context: context), let generation = data.getString(generationKey) else {
                continue
            }
            guard let next = rearmedDate(of: data, at: now, in: timeZone) else {
                continue
            }
            enqueue(identifier: identifier, data: data, generation: generation, date: next, context: context)
        }
    }

    /// The date a queued calendar request's work is enqueued for again when the zone or clock changes at `now`:
    /// its next occurrence in `timeZone`. After a clock change that is often the date the work already has, and
    /// the work still needs its delay counted from the new clock. A request that is already due keeps its work,
    /// which posts the occurrence the system is holding back, as it does in Doze.
    static func rearmedDate(of data: Data, at now: Date, in timeZone: TimeZone) -> Date? {
        guard data.getString(triggerKey) == calendarTrigger else {
            return nil
        }
        guard data.getLong(fireDateKey, Int64(0)) > now.currentTimeMillis else {
            return nil
        }
        return UNCalendarNotificationTrigger.nextDate(matching: calendarComponents(from: data), after: now, in: timeZone)
    }

    /// A new directory for copies of the attachments of the notification with `id`. iOS moves an attachment's file
    /// into its own store when the request is added; the copy keeps the image for as long as the notification can
    /// show it, as its owner may delete the original. Each request gets its own, so a request replacing a notification
    /// still showing leaves that notification's files alone.
    static func newAttachmentStore(id: Int, context: Context) -> java.io.File {
        let directory = java.io.File(java.io.File(attachmentStoresDirectory(context), String(describing: id)), String(describing: System.currentTimeMillis()))
        directory.mkdirs()
        return directory
    }

    static func attachmentStoresDirectory(_ context: Context) -> java.io.File {
        return java.io.File(context.getNoBackupFilesDir(), "skip_usernotifications_attachments")
    }

    /// Copies the file at `url` into `directory` as `name`, returning the copy's URL, or `url` when there is no
    /// directory or the file can't be copied.
    static func store(_ url: URL, as name: String, in directory: java.io.File?) -> URL {
        guard let directory else {
            return url
        }
        do {
            let copy = java.io.File(directory, name)
            java.io.File(url.path).copyTo(copy, overwrite: true)
            return URL(fileURLWithPath: copy.absolutePath)
        } catch {
            logger.warning("keeping the original of a notification attachment, which could not be copied: \(error)")
            return url
        }
    }

    /// Copies are kept this long after their notification stops showing: a snoozed notification is not an active one,
    /// and a notification joins the active ones some time after it's posted.
    private static let attachmentStoreGraceMillis: Long = 24 * 60 * 60 * 1000
    private static let attachmentPruneIntervalMillis: Long = 10 * 60 * 1000
    private static var lastAttachmentPruneMillis: Long = 0

    /// Deletes the attachment copies of notifications that are neither showing nor queued, once their grace period is
    /// over. Runs at most every ten minutes.
    private func pruneAttachmentStores(context: Context) async {
        let now = System.currentTimeMillis()
        guard now - UNUserNotificationCenter.lastAttachmentPruneMillis >= UNUserNotificationCenter.attachmentPruneIntervalMillis else {
            return
        }
        UNUserNotificationCenter.lastAttachmentPruneMillis = now
        let expired = now - UNUserNotificationCenter.attachmentStoreGraceMillis
        let notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as! NotificationManager
        var kept = Set<String>()
        for notification in notificationManager.getActiveNotifications() {
            kept.insert(String(describing: notification.getId()))
        }
        // Queued work can run after its date.
        for identifier in await UNUserNotificationCenter.queuedNotificationIdentifiers(WorkManager.getInstance(context)) {
            kept.insert(String(describing: identifier.hashValue))
        }
        let directories = UNUserNotificationCenter.attachmentStoresDirectory(context).listFiles()
        for index in 0..<(directories?.size ?? 0) {
            let directory = directories![index]
            if !kept.contains(directory.getName()) && directory.lastModified() < expired {
                directory.deleteRecursively()
            }
        }
    }

    private static let categoriesKey = "categories"

    static func saveCategories(_ categories: [UNNotificationCategory], context: Context) {
        let json = org.json.JSONArray()
        // Sorted, as a set's order changes from one process to the next.
        for category in categories.sorted(by: { $0.identifier < $1.identifier }) {
            let actions = org.json.JSONArray()
            for action in category.actions {
                actions.put(org.json.JSONObject().put("identifier", action.identifier).put("title", action.title).put("options", action.options.rawValue))
            }
            let intentIdentifiers = org.json.JSONArray()
            for intentIdentifier in category.intentIdentifiers {
                intentIdentifiers.put(intentIdentifier)
            }
            json.put(org.json.JSONObject().put("identifier", category.identifier).put("actions", actions).put("intentIdentifiers", intentIdentifiers).put("options", category.options.rawValue))
        }
        // An app sets them at every launch, usually unchanged.
        let preferences = context.getSharedPreferences(UNUserNotificationCenter.preferencesName, Context.MODE_PRIVATE)
        let saved = json.toString()
        if preferences.getString(categoriesKey, nil) != saved {
            preferences.edit().putString(categoriesKey, saved).apply()
        }
    }

    static func loadCategories(context: Context) -> [UNNotificationCategory] {
        guard let saved = context.getSharedPreferences(UNUserNotificationCenter.preferencesName, Context.MODE_PRIVATE).getString(categoriesKey, nil) else {
            return []
        }
        var categories: [UNNotificationCategory] = []
        do {
            let json = org.json.JSONArray(saved)
            for i in 0..<json.length() {
                let category = json.getJSONObject(i)
                let actionsJSON = category.getJSONArray("actions")
                var actions: [UNNotificationAction] = []
                for j in 0..<actionsJSON.length() {
                    let action = actionsJSON.getJSONObject(j)
                    actions.append(UNNotificationAction(identifier: action.getString("identifier"), title: action.getString("title"), options: UNNotificationActionOptions(rawValue: action.getInt("options"))))
                }
                let intentsJSON = category.optJSONArray("intentIdentifiers")
                var intentIdentifiers: [String] = []
                for j in 0..<(intentsJSON?.length() ?? 0) {
                    intentIdentifiers.append(intentsJSON!.getString(j))
                }
                categories.append(UNNotificationCategory(identifier: category.getString("identifier"), actions: actions, intentIdentifiers: intentIdentifiers, options: UNNotificationCategoryOptions(rawValue: category.getInt("options"))))
            }
        } catch {
            logger.warning("ignoring unreadable notification categories: \(error)")
        }
        return categories
    }

    /// Delivers the response to a button that doesn't open the app, waiting for the delegate to handle it. Without a
    /// delegate yet, it waits for one, as a tap does.
    func receiveActionResponse(_ response: UNNotificationResponse) async {
        guard let delegate else {
            pendingResponse = response
            return
        }
        await delegate.userNotificationCenter(self, didReceive: response)
    }

    /// A trigger at most this far away posts at once, without a WorkManager job.
    static let immediateDelayMillis: Long = 1000

    /// Posts the notification for `identifier` now, replacing the identifier's pending request.
    static func postRequest(identifier: String, data: Data, context: Context) {
        requestLock.lock()
        defer { requestLock.unlock() }
        WorkManager.getInstance(context).cancelUniqueWork(workName(identifier))
        saveRequest(identifier: identifier, data: data, fireMillis: System.currentTimeMillis(), context: context)
        requestRecords(context).edit().remove(identifier).apply()
        NotificationWorker.post(data, context: context)
    }

    /// Cancels the work of the requests with `identifiers`, whatever their saved dates: work can still be
    /// queued after its date. Returns as soon as the cancellations are handed to WorkManager; the work of
    /// earlier SkipUI versions is swept afterwards, off the caller's thread.
    static func removePendingRequests(identifiers: [String], context: Context) {
        cancelAndForget(identifiers: identifiers, context: context)
        guard !earlierVersionsSwept(context) else {
            return
        }
        // Only an earlier version's work lacks a work name, so a request added after this call is safe from the sweep.
        Task {
            await cancelWorkOfEarlierVersions(identifiers: identifiers, context: context)
        }
    }

    private static func cancelAndForget(identifiers: [String], context: Context) {
        let workManager = WorkManager.getInstance(context)
        requestLock.lock()
        defer { requestLock.unlock() }
        for identifier in identifiers {
            workManager.cancelUniqueWork(workName(identifier))
        }
        forgetRequests(identifiers: identifiers, context: context)
    }

    /// Cancels every request's work, and forgets the requests with `identifiers`: all that are saved.
    static func removeAllPendingRequests(identifiers: [String], context: Context) {
        requestLock.lock()
        defer { requestLock.unlock() }
        // Every notification's work carries this tag, whichever SkipUI version enqueued it, and nothing else does.
        WorkManager.getInstance(context).cancelAllWorkByTag(notificationWorkTag)
        forgetRequests(identifiers: identifiers, context: context)
        requestRecords(context).edit().clear().apply()
    }

    /// The identifiers of the notifications whose work has not run yet.
    static func queuedNotificationIdentifiers(_ workManager: WorkManager) async -> [String] {
        var identifiers: [String] = []
        for work in await notificationWork(taggedWith: notificationWorkTag, workManager) {
            if (work.info.state == WorkInfo.State.ENQUEUED || work.info.state == WorkInfo.State.BLOCKED) && !identifiers.contains(work.identifier) {
                identifiers.append(work.identifier)
            }
        }
        return identifiers
    }

    /// The unfinished work that earlier SkipUI versions enqueued, by request identifier: one request per call,
    /// tagged with the bare identifier. It is looked up the first time a process needs it; no work of that kind
    /// is enqueued any more.
    static var earlierVersionsWork: [String: [java.util.UUID]]? = nil

    /// Whether no work of earlier SkipUI versions is left, so there is none to look up.
    private static func earlierVersionsSwept(_ context: Context) -> Bool {
        return context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE).getBoolean(earlierVersionsSweptKey, false)
    }

    /// Cancels the work that earlier SkipUI versions enqueued for `identifiers`. Only NotificationWorker's work is
    /// cancelled, so the app's own work is never touched, even when it shares a tag with a notification identifier.
    /// Once none is left, later calls look nothing up.
    static func cancelWorkOfEarlierVersions(identifiers: [String], context: Context) async {
        guard !earlierVersionsSwept(context) else {
            return
        }
        let workManager = WorkManager.getInstance(context)
        if earlierVersionsWork == nil {
            var found: [String: [java.util.UUID]] = [:]
            // SKIP NOWARN
            let allWork = await notificationWork(taggedWith: notificationWorkTag, workManager)
            for work in allWork {
                if work.isEarlierVersion && !work.info.state.isFinished {
                    var ids = found[work.identifier] ?? []
                    ids.append(work.info.id)
                    found[work.identifier] = ids
                }
            }
            requestLock.lock()
            if earlierVersionsWork == nil {
                earlierVersionsWork = found
            }
            requestLock.unlock()
        }
        requestLock.lock()
        defer { requestLock.unlock() }
        guard var work = earlierVersionsWork else {
            return
        }
        for identifier in identifiers {
            for id in work[identifier] ?? [] {
                workManager.cancelWorkById(id)
            }
            work[identifier] = nil
        }
        earlierVersionsWork = work
        if work.isEmpty {
            context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE).edit().putBoolean(earlierVersionsSweptKey, true).apply()
        }
    }

    /// The notification work carrying `tag`, each with its request identifier: the work name tag, or the bare
    /// identifier that earlier SkipUI versions tagged it with. Only NotificationWorker's work counts. The read
    /// suspends until WorkManager answers; nothing waits on a thread.
    private static func notificationWork(taggedWith tag: String, _ workManager: WorkManager) async -> [(identifier: String, info: WorkInfo, isEarlierVersion: Bool)] {
        var work: [(identifier: String, info: WorkInfo, isEarlierVersion: Bool)] = []
        // SKIP NOWARN
        let workInfos = await workManager.getWorkInfosByTagFlow(tag).first()
        let iterator = workInfos.iterator()
        while iterator.hasNext() {
            let info = iterator.next() as! WorkInfo
            guard info.tags.contains(notificationWorkTag) else { continue }
            let tags = info.tags.iterator()
            while tags.hasNext() {
                let tag = tags.next() as! String
                if tag.hasPrefix(workNamePrefix) {
                    work.append((identifier: String(tag.dropFirst(workNamePrefix.count)), info: info, isEarlierVersion: false))
                } else if tag != notificationWorkTag {
                    work.append((identifier: tag, info: info, isEarlierVersion: true))
                }
            }
        }
        return work
    }

    private static func requestRecords(_ context: Context) -> SharedPreferences {
        return context.getSharedPreferences(requestsPreferencesName, Context.MODE_PRIVATE)
    }

    /// The work data saved for the request with `identifier`, or nil when there is none.
    static func savedRequestData(identifier: String, context: Context) -> Data? {
        guard let record = requestRecords(context).getString(identifier, nil) else {
            return nil
        }
        return decodeRecord(record)
    }

    /// The request with `identifier` as `pendingNotificationRequests` lists it, rebuilt from its saved work data,
    /// or nil once it was removed. Work that earlier SkipUI versions enqueued saved only its date, and is listed
    /// without content or trigger.
    static func pendingRequest(identifier: String, context: Context) -> UNNotificationRequest? {
        guard let data = savedRequestData(identifier: identifier, context: context) else {
            let preferences = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
            guard preferences.contains("date_" + identifier) else {
                return nil
            }
            return UNNotificationRequest(identifier: identifier, content: UNMutableNotificationContent(), trigger: nil)
        }
        let content = UNMutableNotificationContent()
        content.title = data.getString("title") ?? ""
        content.body = data.getString("body") ?? ""
        content.categoryIdentifier = data.getString(NotificationWorker.categoryKey) ?? ""
        content.threadIdentifier = data.getString(NotificationWorker.threadIdentifierKey) ?? ""
        content.interruptionLevel = UNNotificationInterruptionLevel(rawValue: data.getInt(interruptionLevelKey, UNNotificationInterruptionLevel.active.rawValue)) ?? UNNotificationInterruptionLevel.active
        if data.getBoolean(silentKey, false) {
            content.sound = nil
        }
        var userInfo: [AnyHashable: Any] = [:]
        for (key, value) in data.keyValueMap {
            if NotificationWorker.isUserInfoKey(key), let value {
                userInfo[key] = value
            }
        }
        content.userInfo = userInfo
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger(from: data))
    }

    /// The trigger that `putRequestFields` saved in `data`, with the date its work is due.
    static func trigger(from data: Data) -> UNNotificationTrigger? {
        let repeats = data.getBoolean(repeatsKey, false)
        let trigger = data.getString(triggerKey)
        if trigger == intervalTrigger {
            let result = UNTimeIntervalNotificationTrigger(timeInterval: data.getDouble(intervalKey, 0.0), repeats: repeats)
            result.fireDate = Date(timeIntervalSince1970: Double(data.getLong(fireDateKey, Int64(0))) / 1000.0)
            return result
        } else if trigger == calendarTrigger {
            return UNCalendarNotificationTrigger(dateMatching: calendarComponents(from: data), repeats: repeats)
        }
        return nil
    }

    /// Writes work data as JSON that keeps each value's type.
    private static func encodeRecord(_ data: Data) -> String {
        let json = org.json.JSONObject()
        for (key, value) in data.keyValueMap {
            let entry = org.json.JSONArray()
            if let value = value as? Bool {
                entry.put("b").put(value)
            } else if let value = value as? Int {
                entry.put("i").put(value)
            } else if let value = value as? Int64 {
                entry.put("l").put(value)
            } else if let value = value as? Double {
                entry.put("d").put(value)
            } else if let value = value as? String {
                entry.put("s").put(value)
            } else {
                continue
            }
            json.put(key, entry)
        }
        return json.toString()
    }

    private static func decodeRecord(_ record: String) -> Data? {
        do {
            let json = org.json.JSONObject(record)
            let builder = Data.Builder()
            let keys = json.keys()
            while keys.hasNext() {
                let key = keys.next() as! String
                let entry = json.getJSONArray(key)
                let type = entry.getString(0)
                if type == "b" {
                    builder.putBoolean(key, entry.getBoolean(1))
                } else if type == "i" {
                    builder.putInt(key, entry.getInt(1))
                } else if type == "l" {
                    builder.putLong(key, entry.getLong(1))
                } else if type == "d" {
                    builder.putDouble(key, entry.getDouble(1))
                } else {
                    builder.putString(key, entry.getString(1))
                }
            }
            return builder.build()
        } catch {
            logger.warning("ignoring an unreadable notification request: \(error)")
            return nil
        }
    }

    /// Saves the identifier and its date, so the request can be found and removed later, and its work data, from
    /// which it is listed, repeated and re-armed.
    private static func saveRequest(identifier: String, data: Data, fireMillis: Int64, context: Context) {
        let preferences = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
        let ids = HashSet<String>(preferences.getStringSet("ids", HashSet<String>()) ?? HashSet<String>())
        ids.add(identifier)
        preferences.edit()
            .putStringSet("ids", ids)
            .putLong("date_" + identifier, fireMillis)
            .apply()
        requestRecords(context).edit().putString(identifier, encodeRecord(data)).apply()
    }

    /// Drops the requests with `identifiers` from the saved work data, and those that have not reached their date
    /// from the saved list, which also lists delivered notifications.
    static func forgetRequests(identifiers: [String], context: Context) {
        let preferences = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
        let editor = preferences.edit()
        let records = requestRecords(context).edit()
        let ids = HashSet<String>(preferences.getStringSet("ids", HashSet<String>()) ?? HashSet<String>())
        let now = System.currentTimeMillis()
        for identifier in identifiers {
            records.remove(identifier)
            if preferences.getLong("date_" + identifier, 0) > now {
                ids.remove(identifier)
                editor.remove("date_" + identifier)
            }
        }
        editor.putStringSet("ids", ids)
        editor.apply()
        records.apply()
    }

    private func getAllNotificationRequests() -> [(id: String, timestamp: Long)] {
        let preferences = ProcessInfo.processInfo.androidContext.getSharedPreferences(UNUserNotificationCenter.preferencesName, Context.MODE_PRIVATE)
        let ids = preferences.getStringSet("ids", nil) ?? java.util.HashSet<String>()
        
        var all: [(id: String, timestamp: Long)] = []
        let iterator = ids.iterator()
        while iterator.hasNext() {
            let id = iterator.next() as! String
            let time = preferences.getLong("date_" + id, 0)
            all.append((id: id, timestamp: time))
        }
        
        return all
    }

    private func getPendingNotificationRequests() -> [Any /* UNNotificationRequest */] {
        let now = Date().currentTimeMillis
        return getAllNotificationRequests()
            .filter { $0.timestamp > now }
            .map {
                UNNotificationRequest(identifier: $0.id, content: UNMutableNotificationContent(), trigger: nil)
            }
    }

    private func getDeliveredNotifications() -> [Any /* UNNotification */] {
        let now = Date().currentTimeMillis
        return getAllNotificationRequests()
            .filter { $0.timestamp <= now }
            .map {
                let request = UNNotificationRequest(identifier: $0.id, content: UNMutableNotificationContent(), trigger: nil)
                return UNNotification(request: request, date: Date(timeIntervalSince1970: Double($0.timestamp) / 1000.0))
            }
    }

    /// A tap that arrived before there was a delegate to receive it.
    private var pendingResponse: UNNotificationResponse?

    /// Delivers the tap on a notification this center posted, which opened the app's activity
    /// with `intent`, to the delegate's `didReceive` as the default action, as iOS does. Without a
    /// delegate yet, the tap waits for one. Any other intent is ignored. Returns whether the
    /// intent was such a tap.
    @discardableResult func receiveResponse(from intent: Intent) -> Bool {
        let context = ProcessInfo.processInfo.androidContext
        guard let response = UNUserNotificationCenter.response(from: intent, context: context) else {
            return false
        }
        // iOS removes a notification once one of its actions is chosen; a tap's is auto-cancelled, but its summary may remain.
        NotificationWorker.cancel(ids: [response.notification.request.identifier.hashValue], context: context)
        pendingResponse = response
        deliverPendingResponse()
        return true
    }

    /// Reads the tap that launched `activity`, and the taps that reach it while it runs.
    func receiveResponses(in activity: androidx.activity.ComponentActivity) {
        if let intent = activity.intent {
            receiveResponse(from: intent)
        }
        activity.addOnNewIntentListener(NotificationResponseListener())
    }

    private func deliverPendingResponse() {
        guard let delegate, let response = pendingResponse else {
            return
        }
        pendingResponse = nil
        Task {
            await delegate.userNotificationCenter(self, didReceive: response)
        }
    }

    /// Issues the token that a tap on the notification with `identifier` must present, replacing
    /// the token of any notification posted earlier with that identifier.
    static func issueResponseToken(identifier: String, context: Context) -> String {
        let token = java.util.UUID.randomUUID().toString()
        context.getSharedPreferences(UNUserNotificationCenter.preferencesName, Context.MODE_PRIVATE).edit()
            .putString(responseTokenKey(identifier), token)
            .commit()
        return token
    }

    static func responseTokenKey(_ identifier: String) -> String {
        return "response_token_" + identifier
    }

    /// The default-action response to the tap that opened an activity with `intent`, or nil when
    /// the intent does not present the token of a notification this center posted.
    ///
    /// The activity is exported, so any app can start it with any extras; the token, which only
    /// the notification's own pending intent carries, proves the tap. It is spent here, so the
    /// launch intent the system hands an activity again when it recreates it (after a process
    /// death, or from Recents) yields no second response.
    static func response(from intent: Intent, context: Context) -> UNNotificationResponse? {
        do {
            // Reading an extra unparcels the whole bundle, which throws on a malformed one.
            guard let extras = intent.extras, let identifier = extras.getString(NotificationWorker.identifierKey), let token = extras.getString(NotificationWorker.tokenKey) else {
                return nil
            }
            let preferences = context.getSharedPreferences(UNUserNotificationCenter.preferencesName, Context.MODE_PRIVATE)
            guard token == preferences.getString(responseTokenKey(identifier), nil) else {
                return nil
            }
            preferences.edit().remove(responseTokenKey(identifier)).commit()

            let actionIdentifier = extras.getString(NotificationWorker.actionIdentifierKey) ?? UNNotificationDefaultActionIdentifier
            let postedMillis = extras.getLong(NotificationWorker.dateKey, 0)
            if let bytes = extras.getByteArray(NotificationWorker.dataKey) {
                return NotificationWorker.response(to: Data.fromByteArray(bytes), actionIdentifier: actionIdentifier, postedMillis: postedMillis)
            }
            // An intent posted without the notification's data carries its userInfo only.
            var userInfo: [AnyHashable: Any] = [:]
            for key in extras.keySet() where key != NotificationWorker.identifierKey && key != NotificationWorker.tokenKey && key != NotificationWorker.dateKey && key != NotificationWorker.actionIdentifierKey && key != NotificationWorker.dataKey {
                // NotificationWorker writes these types only.
                if let value = extras.get(key), value is String || value is Bool || value is Int || value is Double {
                    userInfo[key] = value
                }
            }
            let content = UNMutableNotificationContent()
            content.userInfo = userInfo
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            let date = Date(timeIntervalSince1970: Double(postedMillis) / 1000.0)
            return UNNotificationResponse(actionIdentifier: actionIdentifier, notification: UNNotification(request: request, date: date))
        } catch {
            logger.warning("ignoring an unreadable intent: \(error)")
            return nil
        }
    }
    #endif
}

#if SKIP
struct NotificationResponseListener : androidx.core.util.Consumer<Intent> {
    override func accept(value: Intent) {
        UNUserNotificationCenter.current().receiveResponse(from: value)
    }
}
#endif

// SKIP @bridge
public protocol UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive notification: UNNotificationResponse) async

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions

    func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?)
}

extension UNUserNotificationCenterDelegate {
    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive notification: UNNotificationResponse) async {
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        return []
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
    }
}

public struct UNAuthorizationOptions : OptionSet {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let badge = UNAuthorizationOptions(rawValue: 1 << 0) // For bridging
    public static let sound = UNAuthorizationOptions(rawValue: 1 << 1) // For bridging
    public static let alert = UNAuthorizationOptions(rawValue: 1 << 2) // For bridging
    public static let carPlay = UNAuthorizationOptions(rawValue: 1 << 3) // For bridging
    public static let criticalAlert = UNAuthorizationOptions(rawValue: 1 << 4) // For bridging
    public static let providesAppNotificationSettings = UNAuthorizationOptions(rawValue: 1 << 5) // For bridging
    public static var provisional = UNAuthorizationOptions(rawValue: 1 << 6) // For bridging
}

// SKIP @bridge
public final class UNNotification {
    // SKIP @bridge
    public let request: UNNotificationRequest
    // SKIP @bridge
    public let date: Date

    // SKIP @bridge
    public init(request: UNNotificationRequest, date: Date) {
        self.request = request
        self.date = date
    }
}

// SKIP @bridge
public final class UNNotificationRequest : @unchecked Sendable {
    // SKIP @bridge
    public let identifier: String
    // SKIP @bridge
    public let content: UNNotificationContent
    public let trigger: UNNotificationTrigger?
    // SKIP @bridge
    public var bridgedTimeIntervalTrigger: UNTimeIntervalNotificationTrigger? {
        return trigger as? UNTimeIntervalNotificationTrigger
    }
    // SKIP @bridge
    public var bridgedCalendarTrigger: UNCalendarNotificationTrigger? {
        return trigger as? UNCalendarNotificationTrigger
    }

    // SKIP @bridge
    public init(identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?) {
        self.identifier = identifier
        self.content = content
        self.trigger = trigger
    }

    // SKIP @bridge
    public convenience init(identifier: String, content: UNNotificationContent) {
        self.init(identifier: identifier, content: content, trigger: UNPushNotificationTrigger(repeats: false))
    }
}

public let UNNotificationDefaultActionIdentifier = "UNNotificationDefaultActionIdentifier" // For bridging
public let UNNotificationDismissActionIdentifier = "UNNotificationDismissActionIdentifier" // For bridging

// SKIP @bridge
public final class UNNotificationResponse {
    // SKIP @bridge
    public let actionIdentifier: String
    // SKIP @bridge
    public let notification: UNNotification

    @available(*, unavailable)
    public var targetScene: Any? /* UIScene? */ {
        fatalError()
    }

    // SKIP @bridge
    public init(actionIdentifier: String = "UNNotificationDefaultActionIdentifier" /* UNNotificationDefaultActionIdentifier */, notification: UNNotification) {
        self.actionIdentifier = actionIdentifier
        self.notification = notification
    }
}

// SKIP @bridge
public struct UNNotificationActionOptions : OptionSet {
    // SKIP @bridge
    public let rawValue: Int

    // SKIP @bridge
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let authenticationRequired = UNNotificationActionOptions(rawValue: 1 << 0) // For bridging
    public static let destructive = UNNotificationActionOptions(rawValue: 1 << 1) // For bridging
    public static let foreground = UNNotificationActionOptions(rawValue: 1 << 2) // For bridging
}

// SKIP @bridge
public final class UNNotificationAction {
    // SKIP @bridge
    public let identifier: String
    // SKIP @bridge
    public let title: String
    public let options: UNNotificationActionOptions

    public init(identifier: String, title: String, options: UNNotificationActionOptions = []) {
        self.identifier = identifier
        self.title = title
        self.options = options
    }

    // SKIP @bridge
    public convenience init(identifier: String, title: String, bridgedOptions: Int) {
        self.init(identifier: identifier, title: title, options: UNNotificationActionOptions(rawValue: bridgedOptions))
    }

    // SKIP @bridge
    public var bridgedOptions: Int {
        return options.rawValue
    }
}

// SKIP @bridge
public struct UNNotificationCategoryOptions : OptionSet {
    // SKIP @bridge
    public let rawValue: Int

    // SKIP @bridge
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let customDismissAction = UNNotificationCategoryOptions(rawValue: 1 << 0) // For bridging
    public static let allowInCarPlay = UNNotificationCategoryOptions(rawValue: 1 << 1) // For bridging
    public static let hiddenPreviewsShowTitle = UNNotificationCategoryOptions(rawValue: 1 << 2) // For bridging
    public static let hiddenPreviewsShowSubtitle = UNNotificationCategoryOptions(rawValue: 1 << 3) // For bridging
}

/// Its actions become the buttons of the notifications whose `categoryIdentifier` names it.
// SKIP @bridge
public final class UNNotificationCategory : Hashable {
    // SKIP @bridge
    public let identifier: String
    // SKIP @bridge
    public let actions: [UNNotificationAction]
    // SKIP @bridge
    public let intentIdentifiers: [String]
    public let options: UNNotificationCategoryOptions

    public init(identifier: String, actions: [UNNotificationAction], intentIdentifiers: [String], options: UNNotificationCategoryOptions = []) {
        self.identifier = identifier
        self.actions = actions
        self.intentIdentifiers = intentIdentifiers
        self.options = options
    }

    // SKIP @bridge
    public convenience init(identifier: String, actions: [UNNotificationAction], intentIdentifiers: [String], bridgedOptions: Int) {
        self.init(identifier: identifier, actions: actions, intentIdentifiers: intentIdentifiers, options: UNNotificationCategoryOptions(rawValue: bridgedOptions))
    }

    // SKIP @bridge
    public var bridgedOptions: Int {
        return options.rawValue
    }

    public static func ==(lhs: UNNotificationCategory, rhs: UNNotificationCategory) -> Bool {
        return lhs.identifier == rhs.identifier
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(identifier)
    }
}

// SKIP @bridge
public struct UNNotificationPresentationOptions : OptionSet {
    // SKIP @bridge
    public let rawValue: Int

    // SKIP @bridge
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let badge = UNNotificationPresentationOptions(rawValue: 1 << 0) // For bridging
    public static let banner = UNNotificationPresentationOptions(rawValue: 1 << 1) // For bridging
    public static let list = UNNotificationPresentationOptions(rawValue: 1 << 2) // For bridging
    public static let sound = UNNotificationPresentationOptions(rawValue: 1 << 3) // For bridging
    public static let alert = UNNotificationPresentationOptions(rawValue: 1 << 4) // For bridging
}

// SKIP @bridge
public class UNNotificationContent {
    // SKIP @bridge
    public var title: String
    // SKIP @bridge
    public var subtitle: String
    // SKIP @bridge
    public var body: String
    public var badge: NSNumber?
    // SKIP @bridge
    public var bridgedBadge: Int? {
        return badge?.intValue
    }
    // SKIP @bridge
    public var sound: UNNotificationSound?
    // SKIP @bridge
    public var launchImageName: String
    public var userInfo: [AnyHashable: Any]
    // SKIP @bridge
    public var bridgedUserInfo: [AnyHashable: Any] {
        return userInfo.filter { entry in
            let value = entry.value
            return value is Bool || value is Double || value is Float || value is Int || value is Int64 || value is String || value is Array<Any> || value is Dictionary<AnyHashable, Any> || value is Set<AnyHashable>
        }
    }
    // SKIP @bridge
    public var attachments: [UNNotificationAttachment]
    // SKIP @bridge
    public var categoryIdentifier: String
    // SKIP @bridge
    public var threadIdentifier: String
    // SKIP @bridge
    public var targetContentIdentifier: String?
    // SKIP @bridge
    public var summaryArgument: String
    // SKIP @bridge
    public var summaryArgumentCount: Int
    // SKIP @bridge
    public var filterCriteria: String?
    /// Chooses the notification channel the notification posts to: each level has its own importance.
    public var interruptionLevel: UNNotificationInterruptionLevel = UNNotificationInterruptionLevel.active
    // SKIP @bridge
    public var bridgedInterruptionLevel: Int {
        get {
            return interruptionLevel.rawValue
        }
        set {
            interruptionLevel = UNNotificationInterruptionLevel(rawValue: newValue) ?? UNNotificationInterruptionLevel.active
        }
    }

    public init(title: String = "", subtitle: String = "", body: String = "", badge: NSNumber? = nil, sound: UNNotificationSound? = UNNotificationSound.default, launchImageName: String = "", userInfo: [AnyHashable: Any] = [:], attachments: [UNNotificationAttachment] = [], categoryIdentifier: String = "", threadIdentifier: String = "", targetContentIdentifier: String? = nil, summaryArgument: String = "", summaryArgumentCount: Int = 0, filterCriteria: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.badge = badge
        self.sound = sound
        self.launchImageName = launchImageName
        self.userInfo = userInfo
        self.attachments = attachments
        self.categoryIdentifier = categoryIdentifier
        self.threadIdentifier = threadIdentifier
        self.targetContentIdentifier = targetContentIdentifier
        self.summaryArgument = summaryArgument
        self.summaryArgumentCount = summaryArgumentCount
        self.filterCriteria = filterCriteria
    }

    var messageIntent: INSendMessageIntent?
    // SKIP @bridge
    public var bridgedMessageIntent: INSendMessageIntent? {
        get { messageIntent }
        set { messageIntent = newValue }
    }

    // SKIP @bridge
    public static func bridgedContent(title: String, subtitle: String, body: String, badge: Int?, sound: UNNotificationSound?, launchImageName: String, userInfo: [AnyHashable: Any], attachments: [UNNotificationAttachment], categoryIdentifier: String, threadIdentifier: String, targetContentIdentifier: String?, summaryArgument: String, summaryArgumentCount: Int, filterCriteria: String?) -> UNNotificationContent {
        return UNNotificationContent(title: title, subtitle: subtitle, body: body, badge: badge == nil ? nil : NSNumber(value: Int32(badge!)), sound: sound, launchImageName: launchImageName, userInfo: userInfo, attachments: attachments, categoryIdentifier: categoryIdentifier, threadIdentifier: threadIdentifier, targetContentIdentifier: targetContentIdentifier, summaryArgument: summaryArgument, summaryArgumentCount: summaryArgumentCount, filterCriteria: filterCriteria)
    }

    public func mutableCopy() -> Any {
        let copy = UNMutableNotificationContent()
        copy.title = title
        copy.subtitle = subtitle
        copy.body = body
        copy.badge = badge
        copy.sound = sound
        copy.launchImageName = launchImageName
        copy.userInfo = userInfo
        copy.attachments = attachments
        copy.categoryIdentifier = categoryIdentifier
        copy.threadIdentifier = threadIdentifier
        copy.targetContentIdentifier = targetContentIdentifier
        copy.summaryArgument = summaryArgument
        copy.summaryArgumentCount = summaryArgumentCount
        copy.filterCriteria = filterCriteria
        copy.interruptionLevel = interruptionLevel
        copy.messageIntent = messageIntent
        return copy
    }

    public func updating(from provider: UNNotificationContentProviding) throws -> UNNotificationContent {
        let copy = mutableCopy() as! UNMutableNotificationContent
        if let intent = provider as? INSendMessageIntent {
            copy.messageIntent = intent
            if let sender = intent.sender {
                copy.title = sender.displayName
            }
        }
        return copy
    }
}

public protocol UNNotificationContentProviding {
}

public final class UNMutableNotificationContent : UNNotificationContent {
    public override var title: String {
        get { super.title }
        set { super.title = newValue }
    }
    public override var subtitle: String {
        get { super.subtitle }
        set { super.subtitle = newValue }
    }
    public override var body: String {
        get { super.body }
        set { super.body = newValue }
    }
    public override var badge: NSNumber? {
        get { super.badge }
        set { super.badge = newValue }
    }
    public override var sound: UNNotificationSound? {
        get { super.sound }
        set { super.sound = newValue }
    }
    public override var launchImageName: String {
        get { super.launchImageName }
        set { super.launchImageName = newValue }
    }
    public override var userInfo: [AnyHashable: Any] {
        get { super.userInfo }
        set { super.userInfo = newValue }
    }
    public override var attachments: [UNNotificationAttachment] {
        get { super.attachments }
        set { super.attachments = newValue }
    }
    public override var categoryIdentifier: String {
        get { super.categoryIdentifier }
        set { super.categoryIdentifier = newValue }
    }
    public override var threadIdentifier: String {
        get { super.threadIdentifier }
        set { super.threadIdentifier = newValue }
    }
    public override var targetContentIdentifier: String? {
        get { super.targetContentIdentifier }
        set { super.targetContentIdentifier = newValue }
    }
    public override var summaryArgument: String {
        get { super.summaryArgument }
        set { super.summaryArgument = newValue }
    }
    public override var summaryArgumentCount: Int {
        get { super.summaryArgumentCount }
        set { super.summaryArgumentCount = newValue }
    }
    public override var filterCriteria: String? {
        get { super.filterCriteria }
        set { super.filterCriteria = newValue }
    }
    public override var interruptionLevel: UNNotificationInterruptionLevel {
        get { super.interruptionLevel }
        set { super.interruptionLevel = newValue }
    }
}

public enum UNNotificationInterruptionLevel : Int, @unchecked Sendable {
    case passive = 0
    case active = 1
    case timeSensitive = 2
    case critical = 3
}

// SKIP @bridge
public final class UNNotificationSound {
    public let name: UNNotificationSoundName
    // SKIP @bridge
    public var bridgedName: String {
        return name.rawValue
    }
    // SKIP @bridge
    public let volume: Float

    // SKIP @bridge
    public static var `default`: UNNotificationSound {
        return UNNotificationSound(named: UNNotificationSoundName(rawValue: "default"))
    }

    // SKIP @bridge
    public static var defaultCriticalSound: UNNotificationSound {
        return UNNotificationSound(named: UNNotificationSoundName(rawValue: "default_critical"))
    }

    // SKIP @bridge
    public static func defaultCriticalSound(withAudioVolume volume: Float) -> UNNotificationSound {
        return UNNotificationSound(named: UNNotificationSoundName(rawValue: "default_critical"), volume: volume)
    }

    public init(named name: UNNotificationSoundName, volume: Float = Float(0.0)) {
        self.name = name
        self.volume = volume
    }

    // SKIP @bridge
    public convenience init(named name: String, volume: Float) {
        self.init(named: UNNotificationSoundName(rawValue: name), volume: volume)
    }

    public static func soundNamed(_ name: UNNotificationSoundName) -> UNNotificationSound {
        return UNNotificationSound(named: name)
    }
}

public struct UNNotificationSoundName: RawRepresentable, Hashable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public let UNNotificationAttachmentOptionsTypeHintKey = "UNNotificationAttachmentOptionsTypeHintKey"
public let UNNotificationAttachmentOptionsThumbnailHiddenKey = "UNNotificationAttachmentOptionsThumbnailHiddenKey"
public let UNNotificationAttachmentOptionsThumbnailClippingRectKey = "UNNotificationAttachmentOptionsThumbnailClippingRectKey"
public let UNNotificationAttachmentOptionsThumbnailTimeKey = "UNNotificationAttachmentOptionsThumbnailTimeKey"

// SKIP @bridge
public class UNNotificationAttachment {
    // SKIP @bridge
    public let identifier: String
    // SKIP @bridge
    public let url: URL
    // SKIP @bridge
    public let type: String
    // SKIP @bridge
    public let timeShift: TimeInterval
    /// `UNNotificationAttachmentOptionsThumbnailHiddenKey`: the image shows only in the expanded notification.
    // SKIP @bridge
    public let hidesThumbnail: Bool

    // SKIP @bridge
    public init(identifier: String, url: URL, type: String = "public.data", timeShift: TimeInterval = 0, hidesThumbnail: Bool = false) {
        self.identifier = identifier
        self.url = url
        self.type = type
        self.timeShift = timeShift
        self.hidesThumbnail = hidesThumbnail
    }

    public convenience init(identifier: String, url: URL, options: [AnyHashable: Any]? = nil) throws {
        self.init(identifier: identifier, url: url, type: UNNotificationAttachment.type(of: url, hint: UNNotificationAttachment.typeHint(options)), hidesThumbnail: UNNotificationAttachment.hidesThumbnail(options))
    }

    // Kotlin's delegating constructor call can't read the option key globals itself.
    private static func typeHint(_ options: [AnyHashable: Any]?) -> String? {
        return options?[UNNotificationAttachmentOptionsTypeHintKey] as? String
    }

    private static func hidesThumbnail(_ options: [AnyHashable: Any]?) -> Bool {
        return options?[UNNotificationAttachmentOptionsThumbnailHiddenKey] as? Bool ?? false
    }

    public static func attachment(withIdentifier identifier: String, url: URL, options: [AnyHashable: Any]? = nil) throws -> UNNotificationAttachment {
        return try UNNotificationAttachment(identifier: identifier, url: url, options: options)
    }

    /// The type iOS infers from the file extension, unless the options give one.
    // SKIP @bridge
    public static func type(of url: URL, hint: String?) -> String {
        if let hint {
            return hint
        }
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp":
            return "public.image"
        default:
            return "public.data"
        }
    }
}

// SKIP @bridge
public class UNNotificationTrigger {
    
    // SKIP @bridge
    public let repeats: Bool

    // SKIP @bridge
    public init(repeats: Bool) {
        self.repeats = repeats
    }
}

// SKIP @bridge
public final class UNTimeIntervalNotificationTrigger: UNNotificationTrigger {
    
    // SKIP @bridge
    public let timeInterval: TimeInterval
    /// The date the request fires, once it is scheduled.
    var fireDate: Date?
    // SKIP @bridge
    public var bridgedFireDate: Date? {
        return fireDate
    }

    // SKIP @bridge
    public init(timeInterval: TimeInterval, repeats: Bool) {
        self.timeInterval = timeInterval
        super.init(repeats: repeats)
    }

    // SKIP @bridge
    public func nextTriggerDate() -> Date? {
        let now = Date()
        guard let fireDate else {
            return now.addingTimeInterval(self.timeInterval)
        }
        guard fireDate <= now else {
            return fireDate
        }
        // A trigger that has fired has a next date only when it repeats.
        guard repeats && timeInterval > 0.0 else {
            return nil
        }
        let periods = Int(now.timeIntervalSince(fireDate) / timeInterval) + 1
        return fireDate.addingTimeInterval(Double(periods) * timeInterval)
    }
}

// SKIP @bridge
public final class UNCalendarNotificationTrigger: UNNotificationTrigger {
    
    // SKIP @bridge
    public let dateComponents: Any /* DateComponents */
    
    // SKIP @bridge
    public init(dateMatching dateComponents: Any /* DateComponents */, repeats: Bool) {
        self.dateComponents = dateComponents
        super.init(repeats: repeats)
    }

    /// A trigger from components that a bridge can carry: each set component's value by its name in
    /// `componentNames`, and the identifier of the time zone the components name, if any.
    // SKIP @bridge
    public static func bridgedTrigger(components: [String: Int], timeZoneIdentifier: String?, repeats: Bool) -> UNCalendarNotificationTrigger {
        return UNCalendarNotificationTrigger(dateMatching: dateComponents(values: components, timeZoneIdentifier: timeZoneIdentifier), repeats: repeats)
    }

    // SKIP @bridge
    public var bridgedComponents: [String: Int] {
        return UNCalendarNotificationTrigger.componentValues(of: dateComponents as! DateComponents)
    }

    // SKIP @bridge
    public var bridgedTimeZoneIdentifier: String? {
        return (dateComponents as! DateComponents).timeZone?.identifier
    }

    // SKIP @bridge
    public func nextTriggerDate() -> Date? {
        let now = Date()
        guard let nextDate = UNCalendarNotificationTrigger.nextDate(matching: dateComponents as! DateComponents, after: now, in: TimeZone.current) else {
            return nil
        }

        if !self.repeats && nextDate <= now {
            return nil
        }

        return nextDate
    }

    /// The first time after `date` that matches `components`, in the current calendar: at the components'
    /// wall-clock time in their own time zone, or in `timeZone` when they name none. A time that a
    /// daylight-saving change skips falls on the next existing time; one it repeats, on its first instance.
    public static func nextDate(matching components: DateComponents, after date: Date, in timeZone: TimeZone) -> Date? {
        var calendar = components.calendar ?? Calendar.current
        calendar.timeZone = components.timeZone ?? timeZone
        var matching = components
        matching.calendar = nil
        matching.timeZone = nil
        return calendar.nextDate(after: date, matching: matching, matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
    }

    /// The names of the components a calendar trigger carries across a bridge and in its saved work data.
    static let componentNames = ["era", "year", "month", "day", "hour", "minute", "second", "nanosecond", "weekday", "weekdayOrdinal", "quarter", "weekOfMonth", "weekOfYear", "yearForWeekOfYear"]

    /// Each component set in `components`, by its name in `componentNames`.
    static func componentValues(of components: DateComponents) -> [String: Int] {
        var values: [String: Int] = [:]
        if let era = components.era { values["era"] = era }
        if let year = components.year { values["year"] = year }
        if let month = components.month { values["month"] = month }
        if let day = components.day { values["day"] = day }
        if let hour = components.hour { values["hour"] = hour }
        if let minute = components.minute { values["minute"] = minute }
        if let second = components.second { values["second"] = second }
        if let nanosecond = components.nanosecond { values["nanosecond"] = nanosecond }
        if let weekday = components.weekday { values["weekday"] = weekday }
        if let weekdayOrdinal = components.weekdayOrdinal { values["weekdayOrdinal"] = weekdayOrdinal }
        if let quarter = components.quarter { values["quarter"] = quarter }
        if let weekOfMonth = components.weekOfMonth { values["weekOfMonth"] = weekOfMonth }
        if let weekOfYear = components.weekOfYear { values["weekOfYear"] = weekOfYear }
        if let yearForWeekOfYear = components.yearForWeekOfYear { values["yearForWeekOfYear"] = yearForWeekOfYear }
        return values
    }

    /// The components that `componentValues(of:)` named, in the time zone with `timeZoneIdentifier`.
    static func dateComponents(values: [String: Int], timeZoneIdentifier: String?) -> DateComponents {
        var components = DateComponents()
        if let timeZoneIdentifier {
            components.timeZone = TimeZone(identifier: timeZoneIdentifier)
        }
        components.era = values["era"]
        components.year = values["year"]
        components.month = values["month"]
        components.day = values["day"]
        components.hour = values["hour"]
        components.minute = values["minute"]
        components.second = values["second"]
        components.nanosecond = values["nanosecond"]
        components.weekday = values["weekday"]
        components.weekdayOrdinal = values["weekdayOrdinal"]
        components.quarter = values["quarter"]
        components.weekOfMonth = values["weekOfMonth"]
        components.weekOfYear = values["weekOfYear"]
        components.yearForWeekOfYear = values["yearForWeekOfYear"]
        return components
    }
}

public final class UNLocationNotificationTrigger: UNNotificationTrigger {
    public let region: Any /* CLRegion */

    public init(region: Any /* CLRegion */, repeats: Bool) {
        self.region = region
        super.init(repeats: repeats)
    }
}

public final class UNPushNotificationTrigger: UNNotificationTrigger {
    public override init(repeats: Bool) {
        super.init(repeats: repeats)
    }
}

// SKIP @bridge
public enum UNAuthorizationStatus : Int, @unchecked Sendable {
    case notDetermined = 0
    case denied = 1
    case authorized = 2
    @available(iOS 12.0, *)
    case provisional = 3
    @available(iOS 14.0, *)
    case ephemeral = 4
}

@available(iOS 11.0, *)
public enum UNShowPreviewsSetting : Int, @unchecked Sendable {
    case always = 0
    case whenAuthenticated = 1
    case never = 2
}

public enum UNNotificationSetting : Int, @unchecked Sendable {
    case notSupported = 0
    case disabled = 1
    case enabled = 2
}

public enum UNAlertStyle : Int, @unchecked Sendable {
    case none = 0
    case banner = 1
    case alert = 2
}

// SKIP @bridge
public class UNNotificationSettings : NSObject {
    private let _authorizationStatus: UNAuthorizationStatus
    
    // SKIP @bridge
    public var authorizationStatus: UNAuthorizationStatus {
        return _authorizationStatus
    }
    
    public init(authorizationStatus: UNAuthorizationStatus) {
        self._authorizationStatus = authorizationStatus
        super.init()
    }

    /// Android has no app-wide sound setting: each channel's importance decides whether it makes a sound.
    public var soundSetting: UNNotificationSetting {
        return .enabled
    }

    @available(*, unavailable)
    public var badgeSetting: UNNotificationSetting {
        fatalError()
    }

    @available(*, unavailable)
    public var alertSetting: UNNotificationSetting {
        fatalError()
    }

    @available(*, unavailable)
    public var notificationCenterSetting: UNNotificationSetting {
        fatalError()
    }

    @available(*, unavailable)
    public var lockScreenSetting: UNNotificationSetting {
        fatalError()
    }

    @available(*, unavailable)
    public var carPlaySetting: UNNotificationSetting {
        fatalError()
    }

    @available(*, unavailable)
    public var alertStyle: UNAlertStyle {
        fatalError()
    }

    @available(iOS 11.0, *)
    @available(*, unavailable)
    public var showPreviewsSetting: UNShowPreviewsSetting {
        fatalError()
    }

    @available(iOS 12.0, *)
    @available(*, unavailable)
    public var criticalAlertSetting: UNNotificationSetting {
        fatalError()
    }

    @available(iOS 12.0, *)
    @available(*, unavailable)
    public var providesAppNotificationSettings: Bool {
        fatalError()
    }

    @available(iOS 13.0, *)
    @available(*, unavailable)
    public var announcementSetting: UNNotificationSetting {
        fatalError()
    }

    @available(iOS 15.0, *)
    @available(*, unavailable)
    public var timeSensitiveSetting: UNNotificationSetting {
        fatalError()
    }

    @available(iOS 15.0, *)
    @available(*, unavailable)
    public var scheduledDeliverySetting: UNNotificationSetting {
        fatalError()
    }

    @available(iOS 15.0, *)
    @available(*, unavailable)
    public var directMessagesSetting: UNNotificationSetting {
        fatalError()
    }
}

#if SKIP
public class NotificationWorker : Worker {
    /// The extra that carries a notification's request identifier on the intent its tap opens,
    /// which also marks the intent as a tap.
    static let identifierKey = "skip.ui.UNNotificationRequest.identifier"
    /// The extra that carries the time the notification was posted, in milliseconds.
    static let dateKey = "skip.ui.UNNotification.date"
    /// The extra that carries the token proving the intent came from the notification.
    static let tokenKey = "skip.ui.UNNotificationResponse.token"
    /// The URL of the image drawn beside the text: a visible image attachment.
    static let largeIconKey = "image_url"
    /// The URL of the image drawn in the expanded notification.
    static let bigPictureKey = "big_picture_url"
    /// The request's `categoryIdentifier`, whose actions become the notification's buttons.
    static let categoryKey = "skip.ui.UNNotificationContent.categoryIdentifier"
    static let threadIdentifierKey = "skip.ui.UNNotificationContent.threadIdentifier"
    /// The identifiers of the attachments behind the large icon and the expanded picture.
    static let largeIconIdentifierKey = "skip.ui.UNNotificationAttachment.largeIcon"
    static let bigPictureIdentifierKey = "skip.ui.UNNotificationAttachment.bigPicture"
    /// The extra that carries the identifier of the action a button stands for.
    static let actionIdentifierKey = "skip.ui.UNNotificationResponse.actionIdentifier"
    /// The extra that carries whether that action requires an unlock.
    static let authenticationRequiredKey = "skip.ui.UNNotificationAction.authenticationRequired"
    /// The extra that carries the notification's serialized `Data`, from which its response is built.
    static let dataKey = "skip.ui.UNNotification.data"
    static let senderNameKey = "skip.ui.INPerson.displayName"
    static let senderIdentifierKey = "skip.ui.INPerson.customIdentifier"
    static let senderImageKey = "skip.ui.INPerson.image"
    static let conversationIdentifierKey = "skip.ui.INSendMessageIntent.conversationIdentifier"
    /// The keys that describe the notification itself rather than its userInfo.
    static let notificationKeys: Set<String> = ["title", "body", "id", identifierKey, largeIconKey, bigPictureKey, largeIconIdentifierKey, bigPictureIdentifierKey, categoryKey, threadIdentifierKey, senderNameKey, senderIdentifierKey, senderImageKey, conversationIdentifierKey]

    public init(context: Context, params: WorkerParameters) {
        super.init(context, params)
    }
    
    public override func doWork() -> ListenableWorker.Result {
        let inputData = getInputData()
        let context = getApplicationContext()
        // A repeating request's next occurrence is enqueued even when posting this one throws, as it does for an
        // icon that no longer resolves. The enqueue comes after posting: it replaces this work, and WorkManager
        // runs this work again after a process death only while it is still the work under its name.
        let error = kotlin.runCatching { NotificationWorker.post(inputData, context: context) }.exceptionOrNull()
        UNUserNotificationCenter.scheduleNextOccurrence(of: inputData, context: context)
        if let error {
            android.util.Log.e("SkipUI", "Could not post notification \(inputData.getString(NotificationWorker.identifierKey) ?? "")", error)
            return ListenableWorker.Result.failure()
        }
        return ListenableWorker.Result.success()
    }

    /// Posts the notification `inputData` describes.
    static func post(_ inputData: Data, context: Context) {
        // Get the data which should be displayed in the notification.
        let id = inputData.getInt("id", 0)
        let title = inputData.getString("title") ?? ""
        let body = inputData.getString("body") ?? ""
        let passive = inputData.getInt(UNUserNotificationCenter.interruptionLevelKey, UNNotificationInterruptionLevel.active.rawValue) == UNNotificationInterruptionLevel.passive.rawValue
        // A passive request replacing a notification still showing keeps its place in the shade.
        let replacedPostTime = postTimeOfActiveNotification(id: id, context: context)
        let keptPostTime = passive ? replacedPostTime : nil
        let postedMillis = keptPostTime ?? System.currentTimeMillis()

        let intent = launchIntent(context: context)
        
        let bundle = android.os.Bundle()
        let allData = inputData.keyValueMap
        for (key, value) in allData where NotificationWorker.isUserInfoKey(key) {
            if let s = value as? String {
                bundle.putString(key, s)
            } else if let b = value as? Bool {
                bundle.putBoolean(key, b)
            } else if let i = value as? Int {
                bundle.putInt(key, i)
            } else if let d = value as? Double {
                bundle.putDouble(key, d)
            } else {
                bundle.putString(key, value.toString())
            }
        }
        bundle.putLong(NotificationWorker.dateKey, postedMillis)
        bundle.putByteArray(dataKey, inputData.toByteArray())
        if let identifier = inputData.getString(NotificationWorker.identifierKey) {
            bundle.putString(NotificationWorker.identifierKey, identifier)
            bundle.putString(NotificationWorker.tokenKey, UNUserNotificationCenter.issueResponseToken(identifier: identifier, context: context))
        }
        intent?.putExtras(bundle)
        
        // Create the notification channel.
        let level = UNNotificationInterruptionLevel(rawValue: inputData.getInt(UNUserNotificationCenter.interruptionLevelKey, UNNotificationInterruptionLevel.active.rawValue)) ?? UNNotificationInterruptionLevel.active
        let silent = inputData.getBoolean(UNUserNotificationCenter.silentKey, false)
        let channel = NotificationWorker.channel(level: level, silent: silent)
        let notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as! NotificationManager
        if Build.VERSION.SDK_INT >= Build.VERSION_CODES.O {
            notificationManager.createNotificationChannel(NotificationWorker.notificationChannel(channel, context: context))
        }

        // Build the notification.
        // A passive replacement stays in its notification's channel, and so in its section of the shade.
        let channelID = (passive && replacedPostTime != nil ? channelOfActiveNotification(id: id, notificationManager: notificationManager) : nil) ?? channel.id
        let builder = NotificationCompat.Builder(context, channelID)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setPriority(channel.priority)
            .setWhen(postedMillis)
            .setShowWhen(true)
        // A package without a launcher activity has no intent, and updating its pending intent then throws.
        if let intent {
            builder.setContentIntent(PendingIntent.getActivity(context, id, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT))
        }
        let threadIdentifier = inputData.getString(threadIdentifierKey) ?? ""
        if !threadIdentifier.isEmpty {
            builder.setGroup(threadIdentifier)
        }

        let messageIntent = NotificationWorker.messageIntent(in: inputData)
        var largeIcon: android.graphics.Bitmap? = nil
        var picture: android.graphics.Bitmap? = nil
        if let messageIntent, let sender = messageIntent.sender {
            let me = Person.Builder().setName("Me").build()
            let person = sender.androidPerson(context: context)
            let style = NotificationCompat.MessagingStyle(me)
            // An image message shows no text, so the body is its own message.
            style.addMessage(NotificationCompat.MessagingStyle.Message(body, postedMillis, person))
            if let imageURL = inputData.getString(largeIconKey), let uri = NotificationAttachmentProvider.uri(forFileURL: imageURL, context: context) {
                style.addMessage(NotificationCompat.MessagingStyle.Message(body, postedMillis, person).setData("image/*", uri))
            }
            builder.setStyle(style)
            if let shortcutIdentifier = messageIntent.shortcutIdentifier {
                builder.setShortcutId(shortcutIdentifier)
            }
        } else {
            // The small icon is a status bar glyph, drawn from its alpha alone, so an attachment is the large icon instead.
            largeIcon = bitmap(at: inputData.getString(largeIconKey), context: context)
            if let largeIcon {
                builder.setLargeIcon(largeIcon)
            }
            let pictureURL = inputData.getString(bigPictureKey)
            picture = pictureURL == inputData.getString(largeIconKey) ? largeIcon : bitmap(at: pictureURL, context: context)
        }
        // Only an active replacement alerts again. The flag on the replaced notification also keeps SystemUI from
        // counting a passive update as an unread message.
        if passive || replacedPostTime == nil {
            builder.setOnlyAlertOnce(true)
        }
        // setSilent would also move a replacement to a group of its own.
        if (channel.silent || passive) && replacedPostTime == nil {
            builder.setSilent(true)
        }
        if let categoryIdentifier = inputData.getString(categoryKey), !categoryIdentifier.isEmpty,
           let category = UNUserNotificationCenter.loadCategories(context: context).first(where: { $0.identifier == categoryIdentifier }) {
            for action in category.actions {
                addAction(action, to: builder, id: id, inputData: inputData, launchIntent: intent, postedMillis: postedMillis, context: context)
            }
            if category.options.contains(.customDismissAction) {
                let dismissal = receiverIntent(actionIdentifier: UNNotificationDismissActionIdentifier, authenticationRequired: false, inputData: inputData, postedMillis: postedMillis, context: context)
                builder.setDeleteIntent(PendingIntent.getBroadcast(context, id, dismissal, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT))
            }
        }
        if let picture {
            let style = NotificationCompat.BigPictureStyle().bigPicture(picture)
            if largeIcon != nil {
                // Expanded, the picture replaces the thumbnail, as on iOS.
                style.bigLargeIcon(nil as android.graphics.Bitmap?)
            }
            builder.setStyle(style)
        }

        let icon = smallIcon(context: context)
        builder.setSmallIcon(icon)

        // Display the notification.
        notificationManager.notify(id, builder.build())
        // A passive replacement is no news for the summary to carry.
        if !threadIdentifier.isEmpty && keptPostTime == nil {
            postSummary(thread: threadIdentifier, title: title, body: body, postedMillis: postedMillis, channelID: channelID, icon: icon, notificationManager: notificationManager, context: context)
        }
    }

    /// Not listed among the delivered notifications. No auto-cancel, so a tap on the collapsed stack can't clear it.
    private static func postSummary(thread: String, title: String, body: String, postedMillis: Long, channelID: String, icon: IconCompat, notificationManager: NotificationManager, context: Context) {
        let id = summaryID(thread: thread)
        let builder = NotificationCompat.Builder(context, channelID)
            .setContentTitle(title)
            .setContentText(body)
            .setWhen(postedMillis)
            .setGroup(thread)
            .setGroupSummary(true)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setOnlyAlertOnce(true)
            .setSmallIcon(icon)
        if let intent = launchIntent(context: context) {
            builder.setContentIntent(PendingIntent.getActivity(context, id, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT))
        }
        notificationManager.notify(id, builder.build())
    }

    static func summaryID(thread: String) -> Int {
        return ("skip.ui.UNNotification.summary." + thread).hashValue
    }

    /// Cancels the notifications with `ids` and the summaries left without children, which SystemUI removes itself
    /// at most after a swipe or a tap.
    static func cancel(ids: [Int], context: Context) {
        let notificationManager = context.getSystemService(Context.NOTIFICATION_SERVICE) as! NotificationManager
        let (summaries, others) = notificationManager.activeNotifications.partition { ($0.notification.flags & android.app.Notification.FLAG_GROUP_SUMMARY) != 0 }
        let remainingGroups = others.filter { !ids.contains($0.id) }.map { $0.notification.getGroup() }.toSet()
        for id in ids {
            notificationManager.cancel(id)
        }
        for summary in summaries where !remainingGroups.contains(summary.notification.getGroup()) {
            notificationManager.cancel(summary.id)
        }
    }

    private static func launchIntent(context: Context) -> Intent? {
        let intent = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName())
        // SINGLE_TOP hands a running activity the tap as a new intent, where CLEAR_TOP alone would recreate it.
        intent?.addFlags(android.content.Intent.FLAG_ACTIVITY_CLEAR_TOP | android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return intent
    }

    private static func smallIcon(context: Context) -> IconCompat {
        // Notification icon: must be a resource with transparent background and white logo
        // eg: to be used as a default icon must be added in the AndroidManifest.xml with the following code:
        // <meta-data
        // android:name="com.google.firebase.messaging.default_notification_icon"
        // android:resource="@drawable/ic_notification" />
        var resId = context.getResources().getIdentifier("ic_notification", "drawable", context.getPackageName())
        if resId == 0 {
            resId = context.getResources().getIdentifier("ic_launcher", "mipmap", context.getPackageName())
        }
        // createWithResource throws when the id is 0, which fails the worker and
        // the notification is never posted. A platform status icon always exists.
        // createWithResource records the package of the Context it is given, so a
        // framework id is not found in the app package. Load it from the android package.
        if resId == 0 {
            let androidContext = context.createPackageContext("android", 0)
            return IconCompat.createWithResource(androidContext, android.R.drawable.stat_notify_chat)
        }
        return IconCompat.createWithResource(context, resId)
    }

    /// Adds the button for `action`. A `.foreground` one opens the app as a tap does; any other reaches
    /// `NotificationActionReceiver`, which hands the response to the delegate without opening the app, as iOS does.
    private static func addAction(_ action: UNNotificationAction, to builder: NotificationCompat.Builder, id: Int, inputData: Data, launchIntent: Intent?, postedMillis: Long, context: Context) {
        let pendingIntent: PendingIntent
        if action.options.contains(.foreground) {
            guard let launchIntent else {
                return
            }
            // The action makes each button's intent distinct from the tap's and the other buttons'.
            let intent = Intent(launchIntent)
                .setAction(actionIntentPrefix + action.identifier)
                .putExtra(actionIdentifierKey, action.identifier)
            pendingIntent = PendingIntent.getActivity(context, id, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT)
        } else {
            let intent = receiverIntent(actionIdentifier: action.identifier, authenticationRequired: action.options.contains(.authenticationRequired), inputData: inputData, postedMillis: postedMillis, context: context)
            pendingIntent = PendingIntent.getBroadcast(context, id, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT)
        }
        let button = NotificationCompat.Action.Builder(nil as IconCompat?, action.title, pendingIntent)
            .setAuthenticationRequired(action.options.contains(.authenticationRequired))
            .build()
        builder.addAction(button)
    }

    private static let actionIntentPrefix = "skip.ui.UNNotificationAction."

    /// The intent reaching `NotificationActionReceiver` for `actionIdentifier`; the action makes it distinct from the
    /// notification's other intents.
    private static func receiverIntent(actionIdentifier: String, authenticationRequired: Bool, inputData: Data, postedMillis: Long, context: Context) -> Intent {
        return Intent(context, NotificationActionReceiver.self.java)
            .setAction(actionIntentPrefix + actionIdentifier)
            .putExtra(dataKey, inputData.toByteArray())
            .putExtra(actionIdentifierKey, actionIdentifier)
            .putExtra(authenticationRequiredKey, authenticationRequired)
            .putExtra(dateKey, postedMillis)
    }

    /// The response to `actionIdentifier` on the notification `inputData` describes, with the request's content.
    static func response(to inputData: Data, actionIdentifier: String, postedMillis: Long) -> UNNotificationResponse {
        let content = UNMutableNotificationContent()
        content.title = inputData.getString("title") ?? ""
        content.body = inputData.getString("body") ?? ""
        content.categoryIdentifier = inputData.getString(categoryKey) ?? ""
        content.threadIdentifier = inputData.getString(threadIdentifierKey) ?? ""
        content.bridgedInterruptionLevel = inputData.getInt(UNUserNotificationCenter.interruptionLevelKey, UNNotificationInterruptionLevel.active.rawValue)
        var attachments: [UNNotificationAttachment] = []
        if let urlString = inputData.getString(largeIconKey), let url = URL(string: urlString) {
            attachments.append(UNNotificationAttachment(identifier: inputData.getString(largeIconIdentifierKey) ?? "", url: url, type: "public.image"))
        }
        if let urlString = inputData.getString(bigPictureKey), let url = URL(string: urlString) {
            attachments.append(UNNotificationAttachment(identifier: inputData.getString(bigPictureIdentifierKey) ?? "", url: url, type: "public.image", hidesThumbnail: true))
        }
        content.attachments = attachments
        content.messageIntent = messageIntent(in: inputData)
        var userInfo: [AnyHashable: Any] = [:]
        for (key, value) in inputData.keyValueMap where isUserInfoKey(key) {
            if let value {
                userInfo[key] = value
            }
        }
        content.userInfo = userInfo
        let request = UNNotificationRequest(identifier: inputData.getString(identifierKey) ?? "", content: content, trigger: nil)
        let date = Date(timeIntervalSince1970: Double(postedMillis) / 1000.0)
        return UNNotificationResponse(actionIdentifier: actionIdentifier, notification: UNNotification(request: request, date: date))
    }

    static func messageIntent(in inputData: Data) -> INSendMessageIntent? {
        guard let senderName = inputData.getString(senderNameKey) else {
            return nil
        }
        var image: INImage? = nil
        if let imageURLString = inputData.getString(senderImageKey), let imageURL = URL(string: imageURLString) {
            image = INImage(url: imageURL)
        }
        let sender = INPerson(handleValue: nil, displayName: senderName, image: image, customIdentifier: inputData.getString(senderIdentifierKey), isMe: false)
        return INSendMessageIntent(recipients: nil, content: inputData.getString("body"), conversationIdentifier: inputData.getString(conversationIdentifierKey), sender: sender)
    }

    /// When the notification with `id` was posted, if it is still showing.
    private static func postTimeOfActiveNotification(id: Int, context: Context) -> Long? {
        // SKIP REPLACE: return (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).activeNotifications.firstOrNull { it.id == id }?.notification?.`when`
        return nil
    }

    private static func channelOfActiveNotification(id: Int, notificationManager: NotificationManager) -> String? {
        guard Build.VERSION.SDK_INT >= Build.VERSION_CODES.O else {
            return nil
        }
        for notification in notificationManager.getActiveNotifications() where notification.getId() == id {
            return notification.getNotification().getChannelId()
        }
        return nil
    }

    /// Decodes the image at `urlString`, a file or content URL; nil when there is none or it can't be read.
    static func bitmap(at urlString: String?, context: Context) -> android.graphics.Bitmap? {
        guard let urlString else {
            return nil
        }
        do {
            let uri = android.net.Uri.parse(urlString)
            guard let stream = context.getContentResolver().openInputStream(uri) else {
                return nil
            }
            defer { stream.close() }
            return android.graphics.BitmapFactory.decodeStream(stream)
        } catch {
            logger.warning("ignoring an unreadable notification attachment: \(error)")
            return nil
        }
    }

    /// Whether the work data `key` carries a value of the request's `userInfo`.
    static func isUserInfoKey(_ key: String) -> Bool {
        return !notificationKeys.contains(key) && !key.hasPrefix(UNUserNotificationCenter.requestKeyPrefix)
    }

    /// A notification channel: its importance and sound are fixed once it exists, so each combination of
    /// interruption level and sound has its own.
    struct Channel {
        let id: String
        /// The name the system's settings show, unless the app has a string resource named after `id`.
        let name: String
        let importance: Int
        /// The importance before Android 8, which set it per notification.
        let priority: Int
        let silent: Bool
    }

    /// The channel for `level` and sound. An active notification with sound posts to the channel that every
    /// notification posted to before each level had its own.
    static func channel(level: UNNotificationInterruptionLevel, silent: Bool) -> Channel {
        switch level {
        case UNNotificationInterruptionLevel.passive:
            // A low-importance channel makes no sound either way.
            return Channel(id: "skip.ui.notifications.passive", name: "Passive", importance: NotificationManager.IMPORTANCE_LOW, priority: NotificationCompat.PRIORITY_LOW, silent: false)
        case UNNotificationInterruptionLevel.active:
            if silent {
                return Channel(id: "skip.ui.notifications.active.silent", name: "Silent", importance: NotificationManager.IMPORTANCE_DEFAULT, priority: NotificationCompat.PRIORITY_DEFAULT, silent: true)
            }
            // Match AndroidManifest.xml; the name is the app's.
            return Channel(id: "tools.skip.firebase.messaging", name: "", importance: NotificationManager.IMPORTANCE_DEFAULT, priority: NotificationCompat.PRIORITY_DEFAULT, silent: false)
        case UNNotificationInterruptionLevel.timeSensitive:
            if silent {
                return Channel(id: "skip.ui.notifications.timeSensitive.silent", name: "Time Sensitive, Silent", importance: NotificationManager.IMPORTANCE_HIGH, priority: NotificationCompat.PRIORITY_HIGH, silent: true)
            }
            return Channel(id: "skip.ui.notifications.timeSensitive", name: "Time Sensitive", importance: NotificationManager.IMPORTANCE_HIGH, priority: NotificationCompat.PRIORITY_HIGH, silent: false)
        case UNNotificationInterruptionLevel.critical:
            if silent {
                return Channel(id: "skip.ui.notifications.critical.silent", name: "Critical, Silent", importance: NotificationManager.IMPORTANCE_HIGH, priority: NotificationCompat.PRIORITY_MAX, silent: true)
            }
            return Channel(id: "skip.ui.notifications.critical", name: "Critical", importance: NotificationManager.IMPORTANCE_HIGH, priority: NotificationCompat.PRIORITY_MAX, silent: false)
        }
    }

    /// The Android channel for `channel`, named by the app's string resource named after the channel's ID
    /// (`skip_ui_notifications_timeSensitive` for `skip.ui.notifications.timeSensitive`) when it has one.
    static func notificationChannel(_ channel: Channel, context: Context) -> NotificationChannel {
        var name = channel.name
        let resource = context.getResources().getIdentifier(channel.id.replacingOccurrences(of: ".", with: "_"), "string", context.getPackageName())
        if resource != 0 {
            name = context.getString(resource)
        } else if name.isEmpty {
            name = context.getApplicationInfo().loadLabel(context.getPackageManager()).toString()
        }
        let notificationChannel = NotificationChannel(channel.id, name, channel.importance)
        if channel.silent {
            notificationChannel.setSound(nil, nil)
        }
        return notificationChannel
    }
}

public class NotificationAttachmentProvider : android.content.ContentProvider {
    public override init() {
        super.init()
    }

    static func uri(forFileURL fileURL: String, context: Context) -> android.net.Uri? {
        guard let path = android.net.Uri.parse(fileURL).getPath(), let file = storedFile(java.io.File(path), context: context) else {
            return nil
        }
        return android.net.Uri.Builder()
            .scheme("content")
            .authority(context.getPackageName() + ".skipui.notifications")
            .path(String(file.getPath().dropFirst(storesRoot(context).getPath().count)))
            .build()
    }

    private static func storesRoot(_ context: Context) -> java.io.File {
        return UNUserNotificationCenter.attachmentStoresDirectory(context).getCanonicalFile()
    }

    private static func storedFile(_ file: java.io.File, context: Context) -> java.io.File? {
        let resolved = file.getCanonicalFile()
        guard resolved.getPath().hasPrefix(storesRoot(context).getPath() + "/"), resolved.isFile() else {
            return nil
        }
        return resolved
    }

    public override func onCreate() -> Bool {
        return true
    }

    public override func openFile(uri: android.net.Uri, mode: String) throws -> android.os.ParcelFileDescriptor? {
        guard mode == "r", let context = getContext(), let file = NotificationAttachmentProvider.storedFile(java.io.File(NotificationAttachmentProvider.storesRoot(context), uri.getPath() ?? ""), context: context) else {
            throw java.io.FileNotFoundException(uri.toString())
        }
        return android.os.ParcelFileDescriptor.open(file, android.os.ParcelFileDescriptor.MODE_READ_ONLY)
    }

    public override func getType(uri: android.net.Uri) -> String? {
        return "image/*"
    }

    public override func query(uri: android.net.Uri, projection: kotlin.Array<String>?, selection: String?, selectionArgs: kotlin.Array<String>?, sortOrder: String?) -> android.database.Cursor? {
        return nil
    }

    public override func insert(uri: android.net.Uri, values: android.content.ContentValues?) -> android.net.Uri? {
        return nil
    }

    public override func update(uri: android.net.Uri, values: android.content.ContentValues?, selection: String?, selectionArgs: kotlin.Array<String>?) -> Int {
        return 0
    }

    public override func delete(uri: android.net.Uri, selection: String?, selectionArgs: kotlin.Array<String>?) -> Int {
        return 0
    }
}

/// Receives the presses on a notification's buttons that don't open the app, and hands their responses to the delegate.
public class NotificationActionReceiver : BroadcastReceiver {
    public override init() {
        super.init()
    }

    public override func onReceive(context: Context, intent: Intent) {
        guard let bytes = intent.getByteArrayExtra(NotificationWorker.dataKey), let actionIdentifier = intent.getStringExtra(NotificationWorker.actionIdentifierKey) else {
            logger.warning("ignoring a notification button without an action")
            return
        }
        // Before Android 12 a button can't ask for an unlock, so one that requires it does nothing on a locked device.
        let keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as! android.app.KeyguardManager
        if intent.getBooleanExtra(NotificationWorker.authenticationRequiredKey, true) && Build.VERSION.SDK_INT < Build.VERSION_CODES.S && keyguard.isDeviceLocked() {
            return
        }
        let data = Data.fromByteArray(bytes)
        let response = NotificationWorker.response(to: data, actionIdentifier: actionIdentifier, postedMillis: intent.getLongExtra(NotificationWorker.dateKey, System.currentTimeMillis()))
        // Each post issues a new token, which tells whether the delegate posted the notification again.
        let identifier = response.notification.request.identifier
        let preferences = context.getSharedPreferences(UNUserNotificationCenter.preferencesName, Context.MODE_PRIVATE)
        let token = preferences.getString(UNUserNotificationCenter.responseTokenKey(identifier), nil)
        let result = goAsync()
        Task {
            await UNUserNotificationCenter.current().receiveActionResponse(response)
            // iOS removes a notification once one of its actions is chosen.
            if actionIdentifier != UNNotificationDismissActionIdentifier && preferences.getString(UNUserNotificationCenter.responseTokenKey(identifier), nil) == token {
                NotificationWorker.cancel(ids: [data.getInt("id", 0)], context: context)
            }
            result.finish()
        }
    }
}

/// Re-arms the calendar requests when the device's time zone or clock changes, so each fires at its components'
/// wall-clock time where the device is, as on iOS. SkipUI's manifest registers it.
public class NotificationTimeChangeReceiver : BroadcastReceiver {
    public init() {
        super.init()
    }

    public override func onReceive(context: Context, intent: Intent) {
        guard intent.action == Intent.ACTION_TIMEZONE_CHANGED || intent.action == Intent.ACTION_TIME_CHANGED else {
            return
        }
        // The broadcast names the new zone, which the process's default zone may not have adopted yet.
        var timeZone = TimeZone.current
        if let identifier = intent.getStringExtra(Intent.EXTRA_TIMEZONE), let named = TimeZone(identifier: identifier) {
            timeZone = named
        }
        let applicationContext = context.getApplicationContext()
        let result = goAsync()
        Task {
            await UNUserNotificationCenter.rearmCalendarRequests(in: timeZone, context: applicationContext)
            result.finish()
        }
    }
}
#endif
#endif
