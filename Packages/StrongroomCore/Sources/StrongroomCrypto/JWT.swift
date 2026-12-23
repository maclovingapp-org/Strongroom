import CryptoKit
import Foundation

/// A compact JWS (JSON Web Token) with an HMAC signature: what `vault.cryptomator` holds.
public struct HMACJWT: Sendable {
    public enum Algorithm: String, Sendable { case hs256 = "HS256", hs384 = "HS384", hs512 = "HS512" }

    public let header: [String: JSONValue]
    public let payload: [String: JSONValue]
    public let algorithm: Algorithm
    let signingInput: [UInt8]
    let signature: [UInt8]

    public enum ParseError: Error, Equatable, Sendable { case malformed, unsupportedAlgorithm(String) }

    /// Decodes without verifying. Accepts Base64 or Base64url, padded or not (some writers pad).
    public init(compact: String) throws {
        let parts = compact.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let h = Base64.decodeLenient(String(parts[0])),
              let p = Base64.decodeLenient(String(parts[1])),
              let s = Base64.decodeLenient(String(parts[2])),
              case .object(let header)? = try? JSONDecoder().decode(JSONValue.self, from: Data(h)),
              case .object(let payload)? = try? JSONDecoder().decode(JSONValue.self, from: Data(p))
        else { throw ParseError.malformed }
        guard case .string(let alg)? = header["alg"] else { throw ParseError.malformed }
        guard let algorithm = Algorithm(rawValue: alg) else { throw ParseError.unsupportedAlgorithm(alg) }
        self.header = header
        self.payload = payload
        self.algorithm = algorithm
        self.signingInput = Array("\(parts[0]).\(parts[1])".utf8)
        self.signature = s
    }

    public func verify(key: [UInt8]) -> Bool {
        let k = SymmetricKey(data: key)
        let mac: [UInt8]
        switch algorithm {
        case .hs256: mac = Array(HMAC<SHA256>.authenticationCode(for: signingInput, using: k))
        case .hs384: mac = Array(HMAC<SHA384>.authenticationCode(for: signingInput, using: k))
        case .hs512: mac = Array(HMAC<SHA512>.authenticationCode(for: signingInput, using: k))
        }
        return Bytes.constantTimeEqual(mac, signature)
    }

    /// Builds and signs a token with HS256. Keys are written in a fixed order so output is stable.
    public static func sign(header: [(String, JSONValue)], payload: [(String, JSONValue)], key: [UInt8]) -> String {
        let h = Base64.urlEncoded(Array(JSONValue.ordered(header).utf8), padded: false)
        let p = Base64.urlEncoded(Array(JSONValue.ordered(payload).utf8), padded: false)
        let input = Array("\(h).\(p)".utf8)
        let mac = HMAC<SHA256>.authenticationCode(for: input, using: SymmetricKey(data: key))
        return "\(h).\(p).\(Base64.urlEncoded(Array(mac), padded: false))"
    }
}

/// Minimal JSON value for the vault's small configuration files.
public enum JSONValue: Codable, Equatable, Sendable {
    case string(String), int(Int), double(Double), bool(Bool), null
    case object([String: JSONValue]), array([JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .double(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        }
    }

    public var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    public var intValue: Int? {
        switch self { case .int(let i): i; case .double(let d) where d == d.rounded(): Int(d); default: nil }
    }

    /// Serialises an ordered list of top-level keys (values of simple types only).
    static func ordered(_ pairs: [(String, JSONValue)]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let fields = pairs.map { key, value -> String in
            let k = String(decoding: try! encoder.encode(key), as: UTF8.self)
            let v = String(decoding: try! encoder.encode(value), as: UTF8.self)
            return "\(k):\(v)"
        }
        return "{" + fields.joined(separator: ",") + "}"
    }
}
