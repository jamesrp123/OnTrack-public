import CryptoKit
import Foundation

enum AssignmentCardTag {
    static func make(_ kind: String, _ key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8)).prefix(12)
        return "ontrack::\(kind)::" + digest.map { String(format: "%02x", $0) }.joined()
    }
}
