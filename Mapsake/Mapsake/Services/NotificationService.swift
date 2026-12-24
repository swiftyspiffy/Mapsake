//
//  NotificationService.swift
//  Mapsake
//
//  A thin wrapper over UNUserNotificationCenter for the opt-in features (background-sync
//  new-place alerts and friend-update alerts). Local notifications only; no push, no server.
//

import Foundation
import UserNotifications
import OSLog

enum NotificationService {
    @discardableResult
    static func requestAuthorization() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            Log.app.info("Notification authorization granted: \(granted)")
            return granted
        } catch {
            Log.app.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    static func isAuthorized() async -> Bool {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        return s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
    }

    /// Post a local notification immediately.
    static func post(title: String, body: String, id: String = UUID().uuidString) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { error in
            if let error { Log.app.error("Post notification failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Schedule a local notification for a future date (replacing any with the same id). `url` rides
    /// in userInfo so a tap can deep-link (see `AppDelegate.userNotificationCenter(_:didReceive:)`).
    static func schedule(title: String, body: String, id: String, at date: Date, url: String? = nil) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let url { content.userInfo["url"] = url }
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let req = UNNotificationRequest(identifier: id, content: content,
                                        trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
        center.add(req) { error in
            if let error { Log.app.error("Schedule notification failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Cancel pending scheduled notifications by id.
    static func cancel(ids: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
}
