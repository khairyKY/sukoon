import UserNotifications

/// Quiet reminders iOS delivers even when Sukoon is closed. None of them knows your glucose, and none is an alarm.
enum Reminders {
    static func ask() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// 15 minutes after "I've treated it".
    static func checkAgain() {
        Task {
            guard await ask() else { return }
            add("check", t("Check your glucose again", "افحص السكر تاني", "افحص سكرك مجددًا"), t("It's been 15 minutes since you treated a low.", "عدّى ١٥ دقيقة من ساعة ما اتصرّفت.", "مرّت ١٥ دقيقة منذ أن عالجتَ الهبوط."), at: Date().addingTimeInterval(15 * 60))
        }
    }
    static func forgetCheck() { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["check"]) }

    /// A free signature lasts 7 days, and then the app doesn't open. Booked again at every start, so a renewal moves them.
    static func renewal(_ ends: Date) async {
        guard await ask() else { return }
        for (id, hours, left) in [("renew-72", 72, t("3 days", "٣ أيام")), ("renew-48", 48, t("2 days", "يومين", "يومان")), ("renew-24", 24, t("1 day", "يوم", "يوم واحد")), ("renew-12", 12, t("12 hours", "١٢ ساعة"))] {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
            add(id, t("Sukoon stops opening in \(left)", "سكون هيبطّل يفتح خلال \(left)", "سيتوقف سكون عن الفتح خلال \(left)"), t("Open SideStore and tap Refresh All.", "افتح SideStore ودوس Refresh All.", "افتح SideStore واضغط Refresh All."), at: ends.addingTimeInterval(Double(-hours * 3600)))
        }
    }

    private static func add(_ id: String, _ title: String, _ body: String, at date: Date) {
        guard date.timeIntervalSinceNow > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSinceNow, repeats: false)))
    }
}
