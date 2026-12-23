import Foundation
import Testing
@testable import StrongroomCrypto

/// Primitive tests against the published test vectors (RFC 7914, RFC 5297, RFC 3394, RFC 4493).
@Suite struct CryptoTests {
    @Test func scryptRFC7914Vector1() throws {
        let out = try Scrypt.derive(password: [], salt: [], costN: 16, blockSize: 1, parallelism: 1, length: 64)
        #expect(Bytes.hex(out) == "77d6576238657b203b19ca42c18a0497f16b4844e3074ae8dfdffa3fede21442fcd0069ded0948f8326a753a0fc81f17e8d3e0fb2e0d3628cf35e20c38d18906")
    }

    @Test func scryptRFC7914Vector2() throws {
        let out = try Scrypt.derive(password: Array("password".utf8), salt: Array("NaCl".utf8), costN: 1024, blockSize: 8, parallelism: 16, length: 64)
        #expect(Bytes.hex(out) == "fdbabe1c9d3472007856e7190d01e9fe7c6ad7cbc8237830e77376634b3731622eaf30d92e22a3886ff109279d9830dac727afb94a83ee6d8360cbdfa2cc0640")
    }

    @Test func scryptRFC7914Vector3() throws {
        let out = try Scrypt.derive(password: Array("pleaseletmein".utf8), salt: Array("SodiumChloride".utf8), costN: 16384, blockSize: 8, parallelism: 1, length: 64)
        #expect(Bytes.hex(out) == "7023bdcb3afd7348461c06cd81fd38ebfda8fbba904f8e3ea9b543f6545da1f2d5432955613f0fcf62d49705242a9af9e61e85dc0d651e40dfcf017b45575887")
    }

    @Test func scryptRejectsBadParameters() {
        #expect(throws: CryptoError.self) { try Scrypt.derive(password: [], salt: [], costN: 15, blockSize: 1) }
    }

    @Test func cmacRFC4493() throws {
        let key = Bytes.fromHex("2b7e151628aed2a6abf7158809cf4f3c")!
        let msg = Bytes.fromHex("6bc1bee22e409f96e93d7e117393172a")!
        let mac = try key.withUnsafeBytes { try CMAC(key: $0) }
        #expect(Bytes.hex(mac.mac([])) == "bb1d6929e95937287fa37d129b756746")
        #expect(Bytes.hex(mac.mac(msg)) == "070a16b46b4d4144f79bdd9dd04a287c")
    }

    @Test func aesSivRFC5297DeterministicVector() throws {
        let key = Bytes.fromHex("fffefdfcfbfaf9f8f7f6f5f4f3f2f1f0f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")!
        let ad = Bytes.fromHex("101112131415161718191a1b1c1d1e1f2021222324252627")!
        let plain = Bytes.fromHex("112233445566778899aabbccddee")!
        let siv = try AESSIV(rfcKey: key)
        let sealed = try siv.seal(plain, associatedData: [ad])
        #expect(Bytes.hex(sealed) == "85632d07c6e8f37f950acd320a2ecc9340c02b9690c4dc04daef7f6afe5c")
        #expect(try siv.open(sealed, associatedData: [ad]) == plain)
    }

    @Test func aesSivRFC5297NonceBasedVector() throws {
        let key = Bytes.fromHex("7f7e7d7c7b7a79787776757473727170404142434445464748494a4b4c4d4e4f")!
        let ad1 = Bytes.fromHex("00112233445566778899aabbccddeeffdeaddadadeaddadaffeeddccbbaa99887766554433221100")!
        let ad2 = Bytes.fromHex("102030405060708090a0")!
        let nonce = Bytes.fromHex("09f911029d74e35bd84156c5635688c0")!
        let plain = Bytes.fromHex("7468697320697320736f6d6520706c61696e7465787420746f20656e6372797074207573696e67205349562d414553")!
        let sealed = try AESSIV(rfcKey: key).seal(plain, associatedData: [ad1, ad2, nonce])
        #expect(Bytes.hex(sealed) == "7bdb6e3b432667eb06f4d14bff2fbd0fcb900f2fddbe404326601965c889bf17dba77ceb094fa663b7a3f748ba8af829ea64ad544a272e9c485b62a3fd5c0d")
    }

    @Test func aesSivDetectsTampering() throws {
        let siv = try AESSIV(rfcKey: Bytes.random(64))
        var sealed = try siv.seal(Array("report.pdf".utf8), associatedData: [Array("dir".utf8)])
        sealed[20] ^= 1
        #expect(throws: CryptoError.authenticationFailed) { try siv.open(sealed, associatedData: [Array("dir".utf8)]) }
        let clean = try siv.seal(Array("report.pdf".utf8), associatedData: [Array("dir".utf8)])
        #expect(throws: CryptoError.authenticationFailed) { try siv.open(clean, associatedData: [Array("other".utf8)]) }
    }

    @Test func keyWrapRFC3394() throws {
        let kek = Bytes.fromHex("000102030405060708090A0B0C0D0E0F101112131415161718191A1B1C1D1E1F")!
        let key = Bytes.fromHex("00112233445566778899AABBCCDDEEFF000102030405060708090A0B0C0D0E0F")!
        let wrapped = try AESKeyWrap.wrap(key, kek: kek)
        #expect(Bytes.hex(wrapped) == "28c9f404c4b810f4cbccb35cfb87f8263f5786e2d80ed326cbc7f0e71a99f43bfb988b9b7a02dd21")
        #expect(try AESKeyWrap.unwrap(wrapped, kek: kek) == key)
        var wrongKek = kek
        wrongKek[0] ^= 1
        #expect(throws: CryptoError.authenticationFailed) { try AESKeyWrap.unwrap(wrapped, kek: wrongKek) }
    }

    @Test func base32MatchesRFC4648() {
        #expect(Base32.encode(Array("foobar".utf8)) == "MZXW6YTBOI======")
        #expect(Base32.encode(Array(repeating: 0, count: 20)).count == 32)
    }

    @Test func base64UrlKeepsPadding() {
        #expect(Base64.urlEncoded([0xfb, 0xff]) == "-_8=")
        #expect(Base64.urlDecodedStrict("-_8=") == [0xfb, 0xff])
        #expect(Base64.urlDecodedStrict("-_8") == nil)
        #expect(Base64.decodeLenient("+/8") == [0xfb, 0xff])
    }

    @Test func jwtSignsAndVerifies() throws {
        let key = Bytes.random(64)
        let token = HMACJWT.sign(header: [("alg", .string("HS256"))], payload: [("format", .int(8))], key: key)
        let parsed = try HMACJWT(compact: token)
        #expect(parsed.verify(key: key))
        #expect(!parsed.verify(key: Bytes.random(64)))
        #expect(parsed.payload["format"]?.intValue == 8)
    }
}
