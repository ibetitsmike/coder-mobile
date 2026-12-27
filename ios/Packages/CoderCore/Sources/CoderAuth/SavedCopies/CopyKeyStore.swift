import CryptoKit
import Foundation
import Security

public enum CopyKeyError: Error, Equatable {
    /// The wrapped key can never be opened again.
    case lost
    /// It did not work now, which proves nothing about the key.
    case unavailable
}

/// Protects the random key of one account's saved copies.
public protocol CopyKeyStore: Sendable {
    func wrap(_ dataKey: Data, folder: String) throws -> Data
    func unwrap(_ wrapped: Data, folder: String) throws -> Data
    func delete(folder: String) throws
    func folders() throws -> [String]
}

public struct EnclaveCopyKeyStore: CopyKeyStore {
    private let items: any CopyKeyItems
    public init(items: any CopyKeyItems = KeychainCopyKeyItems()) { self.items = items }

    private func makeKey() throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
#if os(iOS)
        guard let access = SecAccessControlCreateWithFlags(nil,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage], nil) else {
            throw CopyKeyError.unavailable
        }
        return try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
#else
        // The package's macOS tests have no entitlement for an access control.
        return try SecureEnclave.P256.KeyAgreement.PrivateKey()
#endif
    }

    private func open(blob: Data, wrapped: Data, folder: String) throws -> Data {
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: blob)
        var recipient = try HPKE.Recipient(privateKey: key, ciphersuite: .P256_SHA256_AES_GCM_256,
            info: Data(folder.utf8), encapsulatedKey: Data(wrapped.prefix(65)))
        return try recipient.open(wrapped.dropFirst(65))
    }

    private func checkEnclave() throws {
        let key = try makeKey()
        var sender = try HPKE.Sender(recipientKey: key.publicKey,
            ciphersuite: .P256_SHA256_AES_GCM_256, info: Data())
        let ciphertext = try sender.seal(Data())
        let wrapped = sender.encapsulatedKey + ciphertext
        _ = try open(blob: key.dataRepresentation, wrapped: wrapped, folder: "")
    }

    public func wrap(_ dataKey: Data, folder: String) throws -> Data {
        guard SecureEnclave.isAvailable else { throw CopyKeyError.unavailable }
        do {
            let key = try makeKey()
            var sender = try HPKE.Sender(recipientKey: key.publicKey,
                ciphersuite: .P256_SHA256_AES_GCM_256, info: Data(folder.utf8))
            let blob = key.dataRepresentation
            let ciphertext = try sender.seal(dataKey)
            try items.write(Data(SHA256.hash(data: blob)) + blob, folder: folder)
            return sender.encapsulatedKey + ciphertext
        } catch { throw CopyKeyError.unavailable }
    }

    public func unwrap(_ wrapped: Data, folder: String) throws -> Data {
        let item: Data?
        do { item = try items.read(folder) } catch { throw CopyKeyError.unavailable }
        guard let item else { throw CopyKeyError.lost }
        let blob = item.dropFirst(32)
        // A changed blob can stop the process inside CryptoKit, where nothing can catch it.
        guard item.count > 32, item.prefix(32) == Data(SHA256.hash(data: blob)) else {
            throw CopyKeyError.lost
        }
        guard wrapped.count > 65 else { throw CopyKeyError.lost }
        do {
            return try open(blob: Data(blob), wrapped: wrapped, folder: folder)
        } catch CryptoKitError.authenticationFailure {
            throw CopyKeyError.lost
        } catch {
            do { try checkEnclave() } catch { throw CopyKeyError.unavailable }
            // The enclave reports a changed blob and a passing failure alike.
            // Only when a new key works at the same moment is the old one lost.
            do { return try open(blob: Data(blob), wrapped: wrapped, folder: folder) }
            catch { throw CopyKeyError.lost }
        }
    }

    public func delete(folder: String) throws { try items.delete(folder) }
    public func folders() throws -> [String] { try items.folders() }
}
