import CryptoKit
import Foundation
import Network
import Security

/// Sistem güven zinciri yerine yaprak sertifikanın SHA-256'sına bakan TLS ayarı.
/// Doğrulama el sıkışmanın içinde koştuğu için bağlantı `.ready` olmadan önce biter; kimlik bilgisi ondan sonra gider.
enum PinnedTLS {
    static func options(queue: DispatchQueue, accept: @escaping (_ sha256: String, _ chain: [SecCertificate]) -> Bool) -> NWProtocolTLS.Options {
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_verify_block(security, { _, trust, complete in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate] ?? []
            guard let leaf = chain.first else { complete(false); return }
            complete(accept(sha256(SecCertificateCopyData(leaf) as Data), chain))
        }, queue)
        return tls
    }

    static func parameters(_ tls: NWProtocolTLS.Options, timeout: Int) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = timeout
        return NWParameters(tls: tls, tcp: tcp)
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Sabit zamanlı karşılaştırma; ilk farklı baytta erken dönmez.
    static func matches(_ actual: String, _ pin: String) -> Bool {
        let a = Array(actual.utf8), b = Array(pin.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
