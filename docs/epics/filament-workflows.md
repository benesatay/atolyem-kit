# Atölyem baskı ve makara iş akışları epic'i

Amaç: linkten baskıya hazırlık ile bağımsız ürün/renk/fiziksel makara yönetimini ortak bir entegrasyon kapısında toplamak.

Birleştirme sırası:
1. `feature/A-11`: hazırlık ve kalıcı makara takibi; beğeni ve filament sorularının ayrılması.
2. `feature/A-12`: ürün → renk → fiziksel makara görünümü; mevcut kayıtları koruyan ek alanlar.
3. `epic/atolyem-workflows` → `main`: alt PR'ların inceleme ve entegrasyon kontrollerinden sonra.

Uygulama ve kit ayrı depolardır; her ikisinde aynı epic adı kullanılır. Kit API/şema PR'ları eşlik eden uygulama PR'larından önce birleştirilir. Alt PR'lar bu epic'i hedefler. Epic'in main PR'ı alt işler tamamlanana kadar taslaktır. Bu belge veya branch düzeni tek başına main'e merge yetkisi değildir.

Kabul: mevcut makara kimlikleri ve baskı bağlantıları korunur; aynı renkli makaraların durumları bağımsız kalır; çok renkli filament tek renge zorlanmaz; Sonra/yeniden açılışta bekleyen filament kontrolü kaybolmaz. Testler geçici arşiv ve sahte servislerle çalışır. Canlı envanter PR hazırlamak için değiştirilmez.

claude-base deposundaki model-uyarlama becerisi bu epic kapsamı dışındadır.
