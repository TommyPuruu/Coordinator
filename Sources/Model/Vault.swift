import CommonCrypto
import CryptoKit
import Foundation

/// Cifratura delle note protette: AES-GCM con chiave derivata dalla password (PBKDF2).
struct VaultHeader: Codable, Equatable, Sendable {
    var salt: Data
    var rounds: UInt32
    /// La chiave delle note, cifrata con quella derivata dalla password.
    var wrappedKey: Data
}

enum Vault {
    static func create(password: String) throws -> (VaultHeader, SymmetricKey) {
        let salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let key = SymmetricKey(size: .bits256)
        let rounds: UInt32 = 600_000
        let wrapped = try seal(key.withUnsafeBytes { Data($0) }, with: derive(password, salt, rounds))
        return (VaultHeader(salt: salt, rounds: rounds, wrappedKey: wrapped), key)
    }

    static func open(_ header: VaultHeader, password: String) -> SymmetricKey? {
        guard let raw = try? unseal(header.wrappedKey, with: derive(password, header.salt, header.rounds)) else { return nil }
        return SymmetricKey(data: raw)
    }

    static func seal(_ data: Data, with key: SymmetricKey) throws -> Data {
        guard let box = try AES.GCM.seal(data, using: key).combined else { throw CocoaError(.coderInvalidValue) }
        return box
    }

    static func unseal(_ data: Data, with key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }

    private static func derive(_ password: String, _ salt: Data, _ rounds: UInt32) -> SymmetricKey {
        var out = [UInt8](repeating: 0, count: 32)
        let bytes = [UInt8](salt)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, bytes, bytes.count,
                             CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, out.count)
        precondition(status == kCCSuccess, "PBKDF2 non riuscita")
        return SymmetricKey(data: out)
    }
}
