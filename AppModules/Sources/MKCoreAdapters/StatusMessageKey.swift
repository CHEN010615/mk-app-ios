private let documentedStatusCodes: Set<UInt32> = [
    10000, 10100, 10200, 10300, 10301,
    20000, 20400, 20600, 20800,
    40000, 40001, 40002, 40100, 40101, 40300, 40301, 40302, 40303,
    40400, 40401, 40402, 40403, 40900, 40901, 40902, 41000, 41500,
    42200, 42201, 42202, 42300, 42500, 42900, 45100, 49900, 49901,
    50000, 50001, 50002, 50003, 50004, 50200, 50201, 50300, 50301,
    50302, 50303, 50400, 50401, 50700, 50701, 52600,
]

public func statusMessageKey(for code: UInt32) -> String {
    if documentedStatusCodes.contains(code) {
        return "status.\(code)"
    }

    let http = code / 100
    switch http {
    // In these groups, the documented 00 message names a specific cause or context.
    case 103, 204, 206, 401, 409, 410, 415, 422, 423, 499, 502, 503, 507:
        return "status.http.\(http)"
    default:
        let genericCode = http * 100
        if documentedStatusCodes.contains(genericCode) {
            return "status.\(genericCode)"
        }
    }

    let statusClass = code / 10_000
    switch statusClass {
    case 1, 2, 4, 5:
        return "status.class.\(statusClass)"
    default:
        preconditionFailure("Unsupported core status class")
    }
}
