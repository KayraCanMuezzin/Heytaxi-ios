import UIKit
import Capacitor
import UserNotifications

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(token, forKey: "heytaxi.apns.token")
        HeyTaxiPushPlugin.active?.notifyListeners("registration", data: ["token": token], retainUntilConsumed: true)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        UserDefaults.standard.removeObject(forKey: "heytaxi.apns.token")
        HeyTaxiPushPlugin.active?.notifyListeners("registrationError", data: ["message": "registration-failed"], retainUntilConsumed: true)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let content = notification.request.content
        if let id = content.userInfo["announcementId"] as? String {
            HeyTaxiPushPlugin.active?.notifyListeners("received", data: ["announcementId": id, "title": content.title, "body": content.body], retainUntilConsumed: true)
        }
        // HEYTAXI shows its own compact foreground strip, not a second iOS banner.
        completionHandler([])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["announcementId"] as? String {
            UserDefaults.standard.set(id, forKey: "heytaxi.apns.pending")
            HeyTaxiPushPlugin.active?.notifyListeners("action", data: ["announcementId": id], retainUntilConsumed: true)
        }
        completionHandler()
    }

    // iOS 27 requires the scene-based life cycle; without it the app is stopped at launch.
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        return ApplicationDelegateProxy.shared.application(app, open: url, options: options)
    }

    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        return ApplicationDelegateProxy.shared.application(application, continue: userActivity, restorationHandler: restorationHandler)
    }
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        // The storyboard named in Info.plist normally provides the window; build it here if it did not.
        if window == nil {
            let created = UIWindow(windowScene: windowScene)
            created.rootViewController = UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() ?? HeyTaxiViewController()
            window = created
        }
        (UIApplication.shared.delegate as? AppDelegate)?.window = window
        window?.makeKeyAndVisible()

        for context in connectionOptions.urlContexts {
            _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, open: context.url, options: [:])
        }
        for activity in connectionOptions.userActivities {
            _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, continue: activity, restorationHandler: { _ in })
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, open: context.url, options: [:])
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        _ = ApplicationDelegateProxy.shared.application(UIApplication.shared, continue: userActivity, restorationHandler: { _ in })
    }
}

class HeyTaxiViewController: CAPBridgeViewController {
    override func capacitorDidLoad() {
        bridge?.registerPluginInstance(HeyTaxiPushPlugin())
    }
}

@objc(HeyTaxiPushPlugin)
public class HeyTaxiPushPlugin: CAPPlugin, CAPBridgedPlugin {
    static weak var active: HeyTaxiPushPlugin?
    public let identifier = "HeyTaxiPushPlugin"
    public let jsName = "HeyTaxiPush"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "getState", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "enable", returnType: CAPPluginReturnPromise)
    ]

    public override func load() { HeyTaxiPushPlugin.active = self }

    private func resolveState(_ call: CAPPluginCall) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let permission: String
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: permission = "granted"
            case .denied: permission = "denied"
            default: permission = "prompt"
            }
            DispatchQueue.main.async {
                let pending = UserDefaults.standard.string(forKey: "heytaxi.apns.pending") ?? ""
                UserDefaults.standard.removeObject(forKey: "heytaxi.apns.pending")
                call.resolve([
                    "permission": permission,
                    "token": permission == "granted" ? UserDefaults.standard.string(forKey: "heytaxi.apns.token") ?? "" : "",
                    "pendingId": pending
                ])
            }
        }
    }

    @objc func getState(_ call: CAPPluginCall) { resolveState(call) }

    @objc func enable(_ call: CAPPluginCall) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            if error != nil { call.reject("notification-permission-failed"); return }
            DispatchQueue.main.async {
                if granted { UIApplication.shared.registerForRemoteNotifications() }
                self.resolveState(call)
            }
        }
    }
}
