import Foundation

/// What the app runs on, for the few words and layouts that differ. Pancham for iPhone shares everything else.
enum Device {
    #if os(iOS)
    static let isPhone = true
    static let name = "iPhone"
    static let settings = "Settings"
    static let noMicrophone = "No microphone could be started. End any call and try again."
    /// Shown in a song's history. iOS doesn't tell an app the name its owner gave the phone.
    static let ownName = name
    #else
    static let isPhone = false
    static let name = "Mac"
    static let settings = "System Settings"
    static let noMicrophone = "No microphone could be started. If the lid is closed, the Mac's own microphone is off."
    static let ownName = Host.current().localizedName ?? name
    #endif
}
