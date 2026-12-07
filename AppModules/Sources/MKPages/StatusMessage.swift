import Foundation
import MKCoreAdapters

public func statusMessage(for code: UInt32) -> String {
    let key = statusMessageKey(for: code)
    return String(localized: String.LocalizationValue(key), bundle: .module)
}
