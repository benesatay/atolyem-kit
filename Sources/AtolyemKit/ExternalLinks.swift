import Foundation

public enum ExternalLinks {
    public static let bambuStudio = URL(fileURLWithPath: "/Applications/BambuStudio.app")
    public static let bambuStudioBundleID = "com.bambulab.bambu-studio"

    public static let bambuStudioExecutable = bambuStudio.appendingPathComponent("Contents/MacOS/BambuStudio")

    public static func preparationLink(_ text: String, profileID: String) -> URL? {
        guard text.count <= 4096, let url = URL(string: text), url.scheme == "https", url.host == "makerworld.com",
              url.user == nil, url.password == nil, url.port == nil,
              ArchiveFiles.firstMatch("^/(?:[a-z]{2}/)?models/[0-9]+(?:[-/].*)?$", url.path) != nil,
              isMakerWorldProfileID(profileID), makerWorldModelID(text) != nil else { return nil }
        return url
    }
    public static func makerWorldProfileID(in link: String) -> String? {
        guard let fragment = URL(string: link)?.fragment, fragment.hasPrefix("profileId-") else { return nil }
        let id = String(fragment.dropFirst(10))
        return preparationLink(link, profileID: id) == nil ? nil : id
    }
    /// MakerWorld model dosyayı uygulamaya indirtmez (Cloudflare `cf-mitigated: challenge`); dosyayı kullanıcı
    /// tarayıcıda indirir, kimlik yalnız reçeteye yazılır.
    static func isMakerWorldProfileID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 20 && id.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Sistem Ayarları → Gizlilik ve Güvenlik → Yerel Ağ.
    public static let localNetworkSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!

    /// Arşivdeki kaynak bağlantısı yalnız HTTPS makerworld.com ise açılır ya da Studio'ya verilir.
    public static func makerWorldModel(_ string: String) -> URL? {
        guard let url = URL(string: string), url.scheme == "https", url.host == "makerworld.com" else { return nil }
        return url
    }

    /// Yalnız açık model sayfasındaki sayısal kimliği kabul eder; ad veya proje benzerliği kullanılmaz.
    public static func makerWorldModelID(_ source: String) -> String? {
        guard let url = makerWorldModel(source), url.user == nil, url.password == nil,
              url.port == nil else { return nil }
        let parts = url.path.split(separator: "/")
        guard let index = parts.firstIndex(of: "models"), index + 2 == parts.count else { return nil }
        let id = String(parts[index + 1].prefix { $0.isASCII && $0.isNumber })
        guard makerWorldDesign(id) != nil else { return nil }
        let suffix = parts[index + 1].dropFirst(id.count)
        guard suffix.isEmpty || suffix.first == "-" else { return nil }
        return id
    }

    /// MakerWorld'ün herkese açık model bilgisi: liste görseli `coverUrl`'i, katalog güncellemesi profilleri, etiketleri ve açıklamayı okur.
    public static func makerWorldDesign(_ id: String) -> URL? {
        guard !id.isEmpty, id.count <= 20, id.allSatisfy(\.isASCII), id.allSatisfy(\.isNumber) else { return nil }
        return URL(string: "https://makerworld.com/api/v1/design-service/design/" + id)
    }

    /// Kullanıcının MakerWorld koleksiyonları sayfası; kullanıcı adı bilinmiyorsa ana sayfa.
    public static func makerWorldCollections(handle: String) -> URL {
        guard ArchiveFiles.fullMatch("[A-Za-z0-9_.-]{1,64}", handle) != nil else { return URL(string: "https://makerworld.com/tr")! }
        return URL(string: "https://makerworld.com/tr/@" + handle + "/collections")!
    }

    /// Kapak görseli yalnız Bambu'nun görsel sunucularından HTTPS ile yüklenir.
    public static func makerWorldCover(_ string: String) -> URL? {
        guard let url = URL(string: string), url.scheme == "https", url.user == nil,
              let host = url.host?.lowercased(), coverHosts.contains(host) else { return nil }
        return url
    }

    static let coverHosts: Set<String> = ["makerworld.bblmw.com", "public-cdn.bblmw.com"]

    /// Önizleme içinde gezinme MakerWorld alt alan adlarına da izin verir (görseller, oturum sayfaları).
    public static func isMakerWorldPage(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "makerworld.com" || host.hasSuffix(".makerworld.com")
    }

    /// MakerWorld'ün giriş sayfası. Önizleme girişe hiç girmez; model sayfası varsayılan tarayıcıda açılır.
    public static func isSignInPage(_ url: URL) -> Bool {
        url.scheme == "https" && url.host?.lowercased() == "bambulab.com"
    }

    /// Bambu Studio'nun macOS'ta kaydettiği şema; MakerWorld'ün "Open in Bambu Studio" düğmesi bunu açar.
    static let studioOpenScheme = "bambustudioopen"

    /// Studio'nun indirmeye güvendiği adresler (`GUI_App.cpp` `is_trusted_model_download_url`); başka adres
    /// Studio'da onay sorar, önizleme onu hiç iletmez.
    static let studioTrustedHosts: Set<String> = [
        "or-cloud-makerlab-prod.s3-accelerate.amazonaws.com", "sh-makerlab-prod.oss-cn-shanghai.aliyuncs.com",
        "public-cdn.bblmw.com", "makerworld.bblmw.cn", "makerworld.bblmw.com",
    ]

    /// `bambustudioopen://<kodlanmış indirme adresi>` güvenilen bir HTTPS adresini taşıyorsa Studio'ya verilecek bağlantı.
    public static func studioOpenRequest(_ url: URL) -> URL? {
        let text = url.absoluteString
        guard url.scheme?.lowercased() == studioOpenScheme, text.count <= 4096,
              let target = String(text.dropFirst(studioOpenScheme.count + 3)).removingPercentEncoding,
              let download = URL(string: target), download.scheme == "https", download.user == nil, download.password == nil,
              let host = download.host?.lowercased(), studioTrustedHosts.contains(host) else { return nil }
        return url
    }
}
