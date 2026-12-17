import AppKit
import Carbon

/// Distinguishes an ordinary launch from macOS opening the app as a login item.
/// A launcher should become ready in the background at login instead of
/// covering the desktop and competing with the login transition.
enum LaunchOrigin {
    static func isLoginItem(event: NSAppleEventDescriptor?) -> Bool {
        guard let event,
              event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication),
              let data = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData)) else {
            return false
        }
        return data.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    static var launchedAsLoginItem: Bool {
        isLoginItem(event: NSAppleEventManager.shared().currentAppleEvent)
    }
}
