import Foundation

/// Studio'nun 3MF'e yazdığı model bilgisi (`3D/3dmodel.model` `<metadata>`). MakerWorld'den gelmeyen dosyada alanlar boştur.
public struct PrintInfo: Equatable, Sendable {
    public var title = ""
    public var designer = ""
    /// `DesignModelId`; MakerWorld bağlantısındaki numara değildir, yalnız aynı modeli tanımak için kullanılır.
    public var designID: String?
    public var profileTitle = ""
    /// Model açıklamasındaki MakerWorld görsel adreslerinin (`…/makerworld/model/DSM<numara>/…`) numaraları.
    /// Bağlantıdaki model numarasıyla aynıdır; `designID` değildir.
    public var makerWorldModelIDs: Set<String> = []
    /// Model ve profil açıklamasının düz metni; HTML etiketleri atılır, en çok 4000 karakter.
    public var description = ""
    public var profileDescription = ""

    public init() {}
}
