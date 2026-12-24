import Foundation

/// Hardware this iPhone has that the system gives no way to ask about, told
/// from its model identifier.
enum DeviceModel {
    /// "iPhone15,2" and the like. The simulator reports the Mac's architecture,
    /// and the simulated device separately.
    static let identifier: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()

    /// What the iPhone is sold as, such as "iPhone 15 Pro". Nil for an iPad, a
    /// Mac, or an iPhone newer than this list.
    static var name: String? { names[identifier] }

    /// Every iPhone that runs iOS 17 or later, as Xcode names them.
    private static let names = [
        "iPhone11,2": "iPhone XS",
        "iPhone11,4": "iPhone XS Max",
        "iPhone11,6": "iPhone XS Max",
        "iPhone11,8": "iPhone XR",
        "iPhone12,1": "iPhone 11",
        "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max",
        "iPhone12,8": "iPhone SE (2nd generation)",
        "iPhone13,1": "iPhone 12 mini",
        "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro",
        "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini",
        "iPhone14,5": "iPhone 13",
        "iPhone14,6": "iPhone SE (3rd generation)",
        "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",
        "iPhone18,1": "iPhone 17 Pro",
        "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17",
        "iPhone18,4": "iPhone Air",
        "iPhone18,5": "iPhone 17e",
        "iPhone19,2": "iPhone 18 Pro",
        "iPhone19,3": "iPhone 18 Pro Max",
        "iPhone19,4": "iPhone Duo",
        "iPhone19,7": "iPhone 18 Pro Max",
    ]

    /// "iPhone15,2" is generation 15. iPads and anything else give nil.
    private static let iPhoneGeneration: Int? = {
        guard identifier.hasPrefix("iPhone") else { return nil }
        return Int(identifier.dropFirst("iPhone".count).prefix { $0.isNumber })
    }()

    /// The 15 Pro, `iPhone16,1`, was the first with the Action button, and
    /// every iPhone since has one, the 16e included. The plain 15 is still
    /// `iPhone15,4`.
    static let hasActionButton: Bool = {
        guard let generation = iPhoneGeneration else { return false }
        return generation >= 16
    }()

    /// The 13 Pro and 14 Pro, and their Max models, record ProRes but not
    /// Apple Log. Every iPhone since that records ProRes records Log too.
    static let recordsProResWithoutLog = ["iPhone14,2", "iPhone14,3", "iPhone15,2", "iPhone15,3"].contains(identifier)
}
