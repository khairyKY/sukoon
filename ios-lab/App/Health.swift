import CryptoKit
import Foundation
import HealthKit
import SukoonCore
import SwiftUI

/// Apple Health, the iPhone's own shared store: meals and workouts from other apps in, your own readings out.
/// Nothing from here is ever a reading in Sukoon, so it can't set off or quiet an alarm.
@MainActor
final class Health: ObservableObject {
    static let shared = Health()

    @AppStorage("health.on") var on = false { willSet { objectWillChange.send() } }
    @AppStorage("health.meals") var meals = true { willSet { objectWillChange.send() } }
    @AppStorage("health.workouts") var workouts = true { willSet { objectWillChange.send() } }
    @AppStorage("health.share") var share = true { willSet { objectWillChange.send() } }
    /// Steps and litres since midnight, as Now's numbers.
    @Published private(set) var today: [HomeStat: Double] = [:]
    @Published private(set) var result: String?
    @Published private(set) var problem: String?
    @Published private(set) var busy = false

    private let store = HKHealthStore()
    private var lastSync = Date.distantPast
    private let glucose = HKQuantityType(.bloodGlucose)
    private let steps = HKQuantityType(.stepCount), water = HKQuantityType(.dietaryWater)
    private static let nutrients: [(HKQuantityTypeIdentifier, WritableKeyPath<LogEntry, Double?>, HKUnit)] = [
        (.dietaryCarbohydrates, \.value, .gram()), (.dietaryFiber, \.fiber, .gram()), (.dietarySugar, \.sugar, .gram()),
        (.dietaryProtein, \.protein, .gram()), (.dietaryFatTotal, \.fat, .gram()), (.dietaryEnergyConsumed, \.kcal, .kilocalorie()),
    ]

    var available: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Asks once; Apple Health shows its own page with a switch for each kind.
    func connect(_ app: AppModel) async {
        problem = nil
        var read: Set<HKObjectType> = [steps, water, .workoutType()]
        read.formUnion(Self.nutrients.map { HKQuantityType($0.0) })
        do {
            try await store.requestAuthorization(toShare: [glucose], read: read)
            on = true
            await sync(app, now: true)
        } catch { failed(error) }
    }

    func disconnect() {
        on = false
        today = [:]
        result = nil
        problem = nil
    }

    /// Safe to call often: at most once in ten minutes unless `now`.
    func sync(_ app: AppModel, now: Bool = false) async {
        guard on, available, !busy, app.source == .cloud, app.own, let me = app.me,
              now || lastSync.timeIntervalSinceNow < -600 else { return }
        busy = true
        defer { busy = false }
        lastSync = Date()
        do {
            today = [:]
            // Today's numbers, each on its own: one that isn't allowed doesn't hide the other.
            if let n = try? await total(steps, .count()) { today[.steps] = n }
            if let n = try? await total(water, .liter()) { today[.water] = n }
            let since = Date().addingTimeInterval(-7 * 86_400)
            var found: [LogEntry] = []
            if meals { found += try await foods(since: since) }
            if workouts { found += try await exercise(since: since) }
            guard app.me == me, app.own, app.source == .cloud else { return } // switched meanwhile
            let changes = HealthImport.changes(found: found, log: app.mine, seen: seen(me), since: since)
            guard changes.save.isEmpty || app.log(changes.save), changes.gone.allSatisfy(app.delete) else {
                problem = t("Couldn't save to your logbook.", "معرفناش نحفظ في السجل.", "تعذّر الحفظ في سجلك.")
                return
            }
            keepSeen(me, changes.seen)
            if share { try await send(app.feed.readings) }
            problem = nil
            result = t("Checked \(time(Date())): \(changes.added) new, \(changes.save.count - changes.added) updated.",
                       "اتشيّك \(time(Date())): \(changes.added) جديد، \(changes.save.count - changes.added) اتحدّث.",
                       "آخر تحقّق \(time(Date())): \(changes.added) جديد، \(changes.save.count - changes.added) محدّث.")
        } catch { failed(error) }
    }

    private func failed(_ error: Error) {
        problem = error.localizedDescription.contains("entitlement")
            ? t("This install of Sukoon can't use Apple Health. A free Apple account may not allow it.",
                "نسخة سكون دي مش قادرة تستخدم Apple Health. ممكن حساب أبل المجاني مايسمحش بيه.",
                "لا يمكن لهذه النسخة من سكون استخدام Apple Health. قد لا يسمح به حساب Apple المجاني.")
            : t("Couldn't reach Apple Health.", "معرفناش نوصل لـ Apple Health.", "تعذّر الوصول إلى Apple Health.")
    }

    // MARK: in

    private func total(_ type: HKQuantityType, _ unit: HKUnit) async throws -> Double? {
        let day = HKQuery.predicateForSamples(withStart: Calendar.current.startOfDay(for: Date()), end: Date())
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: type, predicate: day), options: .cumulativeSum)
        return try await query.result(for: store)?.sumQuantity()?.doubleValue(for: unit)
    }

    private func foods(since: Date) async throws -> [LogEntry] {
        var rows: [HealthImport.Nutrient] = []
        let week = HKQuery.predicateForSamples(withStart: since, end: Date())
        for (id, path, unit) in Self.nutrients {
            let samples = try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: week)], sortDescriptors: []).result(for: store)
            rows += samples.filter(notOurs).map {
                HealthImport.Nutrient(source: $0.sourceRevision.source.bundleIdentifier, from: $0.startDate, to: $0.endDate, path: path,
                                      amount: $0.quantity.doubleValue(for: unit), name: $0.metadata?[HKMetadataKeyFoodType] as? String)
            }
        }
        return HealthImport.meals(rows)
    }

    private func exercise(since: Date) async throws -> [LogEntry] {
        let week = HKQuery.predicateForSamples(withStart: since, end: Date())
        let all = try await HKSampleQueryDescriptor(predicates: [.workout(week)], sortDescriptors: []).result(for: store)
        return all.filter { notOurs($0) && $0.duration >= 600 }.map { workout in
            var entry = LogEntry(id: workout.uuid, at: workout.startDate, kind: .activity, value: (workout.duration / 60).rounded(), note: Self.name(workout.workoutActivityType))
            entry.source = workout.sourceRevision.source.bundleIdentifier
            return entry
        }
    }

    private func notOurs(_ sample: HKSample) -> Bool { sample.sourceRevision.source != .default() }

    private static func name(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: S("workout_run")
        case .walking: S("workout_walk")
        case .cycling: S("workout_bike")
        case .swimming: S("workout_swim")
        case .hiking: S("workout_hike")
        case .yoga: S("workout_yoga")
        case .soccer: S("workout_football")
        case .highIntensityIntervalTraining: S("workout_hiit")
        case .traditionalStrengthTraining, .functionalStrengthTraining: S("workout_strength")
        default: S("workout_other")
        }
    }

    /// What was brought in before: one of these that is gone from the logbook was deleted by you, and stays gone.
    private func seen(_ me: UUID) -> Set<UUID> { Set((UserDefaults.standard.stringArray(forKey: "health.seen.\(me)") ?? []).compactMap(UUID.init)) }
    private func keepSeen(_ me: UUID, _ ids: Set<UUID>) { UserDefaults.standard.set(ids.map(\.uuidString), forKey: "health.seen.\(me)") }

    // MARK: out

    /// Apple Health replaces a sample with the same sync name, so sending one twice leaves one.
    private func send(_ readings: [Reading]) async throws {
        guard store.authorizationStatus(for: glucose) == .sharingAuthorized else { return }
        let key = "health.sent", sent = UserDefaults.standard.object(forKey: key) as? Date ?? .distantPast
        // Three hours back each time, as the feed does: the other phone sends what it caught up on after a gap.
        let new = readings.filter { $0.at > sent.addingTimeInterval(-3 * 3600) }
        guard let last = new.last else { return }
        let unit = HKUnit.gramUnit(with: .milli).unitDivided(by: .literUnit(with: .deci))
        try await store.save(new.map {
            HKQuantitySample(type: glucose, quantity: HKQuantity(unit: unit, doubleValue: Double($0.mgDl)), start: $0.at, end: $0.at,
                             metadata: [HKMetadataKeySyncIdentifier: "sukoon-\(Int($0.at.timeIntervalSince1970))", HKMetadataKeySyncVersion: 1])
        })
        UserDefaults.standard.set(last.at, forKey: key)
    }
}
