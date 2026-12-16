import Foundation
import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
#else
import MKCoreAdapters
#endif

public func statusMessage(for code: UInt32) -> String {
    let key = statusMessageKey(for: code)
    return String(localized: String.LocalizationValue(key), bundle: .module)
}

func pageError(_ error: any Error) -> Status {
    if case CoreError.Failure(let status) = error { return status }
    return Status(code: 50000, retryable: false)
}
