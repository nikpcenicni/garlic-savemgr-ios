import Foundation
public func privateAddress(_ value: String) -> Bool {
    let parts = value.components(separatedBy: ".")
    guard parts.count == 4, parts.allSatisfy({ matches($0, "0|[1-9][0-9]{0,2}") }) else { return false }
    let numbers = parts.compactMap { Int($0) }
    guard numbers.count == 4, numbers.allSatisfy({ $0 <= 255 }) else { return false }
    return numbers[0] == 10 || numbers[0] == 172 && (16...31).contains(numbers[1]) ||
        numbers[0] == 192 && numbers[1] == 168
}

