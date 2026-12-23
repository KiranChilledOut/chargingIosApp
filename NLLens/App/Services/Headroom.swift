import Foundation
import os

/// How much more memory iOS lets this process have.
///
/// Only the share-sheet extension has reason to ask. It gets about 120 MB
/// where the app gets gigabytes, and iOS ends one that goes over without a
/// word to anyone.
enum Headroom {

    /// Nil when iOS does not say, as in a simulator.
    static var megabytes: Int? {
        let bytes = os_proc_available_memory()
        return bytes > 0 ? Int(bytes) / 1_048_576 : nil
    }

    /// Whether another picture can be opened and read. Text recognition keeps
    /// a little more each time and does not give it back, so this is asked
    /// before every one instead of counting pictures.
    static var fitsAnotherPicture: Bool {
        guard BuildSettings.isExtension, let megabytes else { return true }
        return megabytes >= 35
    }

    // MARK: - For the developer page

    // How close the last share came to the limit. Only a real iPhone knows, so
    // builds run from Xcode write it down.

    #if OWNER_BUILD
    private static let key = "nllens.leastHeadroom"
    private static var shared: UserDefaults? { BuildSettings.appGroup.flatMap { UserDefaults(suiteName: $0) } }
    private static var timer: DispatchSourceTimer?
    private static var tightest = Int.max

    /// Megabytes left at the tightest moment of the last share.
    static var least: Int? { shared?.object(forKey: key) as? Int }
    #endif

    /// Looks often, because the peak is in the middle of reading a picture and
    /// gone a moment later.
    static func watch() {
        #if OWNER_BUILD
        guard BuildSettings.isExtension, megabytes != nil else { return }
        timer?.cancel()
        tightest = .max
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "nllens.headroom", qos: .userInitiated))
        timer.schedule(deadline: .now(), repeating: .milliseconds(25))
        timer.setEventHandler {
            guard let now = megabytes, now < tightest else { return }
            tightest = now
            shared?.set(now, forKey: key)
        }
        timer.resume()
        Self.timer = timer
        #endif
    }
}
