import Foundation

public enum QBValue: Sendable, Equatable {
    case integer(Int)
    case long(Int)
    case single(Double)
    case double(Double)
    case string(String)
    case bool(Bool)
    case record(typeName: String, fields: [String: QBValue])

    public var asDouble: Double {
        switch self {
        case .integer(let v), .long(let v): return Double(v)
        case .single(let v), .double(let v): return v
        case .string(let v): return Double(v) ?? 0
        case .bool(let v): return v ? -1 : 0
        case .record: return 0
        }
    }

    /// Whole-number value. Fractions round to the nearest even number, as in QuickBASIC.
    public var asInt: Int {
        switch self {
        case .integer(let v), .long(let v): return v
        case .single(let v), .double(let v): return Int(rounding: v)
        case .string(let v): return Int(rounding: Double(v) ?? 0)
        case .bool(let v): return v ? -1 : 0
        case .record: return 0
        }
    }

    public var asString: String {
        switch self {
        case .integer(let v), .long(let v): return String(v)
        case .single(let v): return Self.format(v, significantDigits: 7)
        case .double(let v): return Self.format(v, significantDigits: 15)
        case .string(let v): return v
        case .bool(let v): return v ? "-1" : "0"
        case .record(let typeName, _): return "{\(typeName)}"
        }
    }

    public var asBool: Bool {
        switch self {
        case .bool(let v): return v
        case .integer(let v), .long(let v): return v != 0
        case .single(let v), .double(let v): return v != 0
        case .string(let v): return !v.isEmpty && v != "0"
        case .record: return true
        }
    }

    public static func from(_ value: Double, type: QBType) -> QBValue {
        switch type {
        case .integer: return .integer(Int(rounding: value))
        case .long: return .long(Int(rounding: value))
        case .single: return .single(value)
        case .double: return .double(value)
        case .string: return .string(QBValue.single(value).asString)
        case .variant, .userType:
            // Whole numbers stay exact up to 2^53, the limit of Double.
            return value.rounded() == value && abs(value) < 9_007_199_254_740_992
                ? .integer(Int(value))
                : .single(value)
        }
    }

    private static func format(_ value: Double, significantDigits: Int) -> String {
        if value.rounded() == value, abs(value) < 1e15 {
            return String(Int(value))
        }
        return String(format: "%.\(significantDigits)g", value).uppercased()
    }
}

extension Int {
    /// Rounds half to even and clamps, so NaN and huge values can never trap.
    init(rounding value: Double) {
        guard !value.isNaN else { self = 0; return }
        let limit = 9_007_199_254_740_992.0
        self = Int(Swift.min(Swift.max(value.rounded(.toNearestOrEven), -limit), limit))
    }
}

extension QBType {
    var isNumeric: Bool {
        switch self {
        case .integer, .long, .single, .double: return true
        case .string, .variant, .userType: return false
        }
    }
}
