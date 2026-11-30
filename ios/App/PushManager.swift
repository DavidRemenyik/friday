import FridayChat
import Foundation
import UIKit
import UserNotifications

@MainActor
final class PushManager: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    @Published var deviceToken: String?
    @Published var pendingEventID: String?

    private var lastSyncedToken: String?
    private var requestedAuthorization = false

    private var deviceID: String {
        let key = "friday.pushDeviceID"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString.lowercased()
        UserDefaults.standard.set(created, forKey: key)
        return created
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func requestAuthorizationAndRegister() {
        guard !requestedAuthorization else { return }
        requestedAuthorization = true
        Task {
            do {
                let granted = try await UNUserNotificationCenter.current()
                    .requestAuthorization(options: [.alert, .sound, .badge])
                if granted {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            } catch {
                NSLog("Push authorization failed: \(error.localizedDescription)")
            }
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        self.deviceToken = deviceToken.map { String(format: "%02x", $0) }.joined()
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("APNs registration failed: \(error.localizedDescription)")
    }

    func syncTokenIfNeeded(account: ChatAccount) async {
        guard let token = deviceToken, !token.isEmpty, token != lastSyncedToken else { return }
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        do {
            try await ContextClient(account: account).registerPush(
                token: token,
                environment: environment,
                deviceID: deviceID
            )
            lastSyncedToken = token
        } catch {
            NSLog("Push token sync failed: \(error.localizedDescription)")
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let eventID = (info["eventId"] as? String) ?? (info["event_id"] as? String)
        if let eventID, !eventID.isEmpty {
            await MainActor.run {
                self.pendingEventID = eventID
            }
        }
    }
}
