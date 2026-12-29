import CommonCrypto
import Foundation
import LocalAuthentication
import SchoolSession

/// Device authentication only gates opening the visible school ceremony. A local
/// success can never issue an assertion or authorize access to academic records.
struct BiometricPasskeyProvider: PasskeyAssertionProvider {
    func assertion(for loginURL: URL) async throws -> PasskeyAssertion {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .unavailable }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                   localizedReason: "验证身份后，在学校网页中继续登录") else {
                throw SchoolSyncError.challengeCancelled
            }
            return .interactiveWeb
        } catch {
            throw SchoolSyncError.challengeCancelled
        }
    }
}

/// Use Apple's implementation of the CAS password envelope. No key or password is stored.
struct SystemCASPasswordEncryption: CASPasswordEncrypting {
    func encrypt(_ plaintext: Data, key: Data, iv: Data) throws -> Data {
        guard [16, 24, 32].contains(key.count), iv.count == kCCBlockSizeAES128 else {
            throw SchoolSyncError.unsupportedPortalResponse
        }
        var output = Data(count: plaintext.count + kCCBlockSizeAES128)
        var length = 0
        let status = output.withUnsafeMutableBytes { destination in
            key.withUnsafeBytes { keyBytes in
                iv.withUnsafeBytes { ivBytes in
                    plaintext.withUnsafeBytes { source in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, keyBytes.count, ivBytes.baseAddress,
                                source.baseAddress, source.count, destination.baseAddress, destination.count, &length)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw SchoolSyncError.unsupportedPortalResponse }
        return Data(output.prefix(length))
    }
}
