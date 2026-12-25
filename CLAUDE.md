# AtolyemKit

Atölyem uygulamasının bağımsız Swift paketi: arşiv (`Archive/`), modeller ve kurallar (`Models/`),
`ExternalLinks` ve yazıcı istemcisi (`Printer/`). Yalnız Foundation, Network, Security, CryptoKit ve
Compression kullanır, AppKit/SwiftUI import etmez. Uygulamanın klasörlerine, verisine ya da script'lerine başvurmaz;
testleri ve fixture'ları kendi içindedir (`Tests/AtolyemKitTests`, `Tests/Fixtures`). Uygulama (`atolyem` reposu) bu
paketi GitHub'daki sürüm etiketinden alır; kit uygulamanın yanında klonluysa uygulamanın `verify.py`'si onu yandaki
klasörden derler ve public API değişikliği orada derlenip test edilir.

## Build ve test

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
```

`swift test` Command Line Tools seçiliyken `XCTest` modülünü bulamaz; Xcode'un toolchain'i verilir.

`main`'e doğrudan commit atılmaz; her iş `feature/A-<n>` branch'inde yapılır ve `main`'e PR ile girer. Numara,
commit/push/PR ve kurulu uygulamanın yenilenmesi kuralları uygulama reposunun `CLAUDE.md`'sindedir.

## Katmanlar

- Kayıt modelleri (`PrintJob`, `ArchiveVersion`, `Filament`, …) uygulamanın kayıt dosyasındaki alan adlarını taşır; `CodingKeys` ile
  yeniden adlandırılmaz. Sonradan eklenen alan eksik belgede boş sayılır (`decodeIfPresent`). Hata metni
  `ArchiveError.describe`'dan gelir.
- `ArchiveStore` yerel arşivdir: `projects/<kimlik>` klasörleri ve manifestleri, sürüm klasörleri ve `version.json`'ları
  (dosya yolu ve SHA-256 özetleri), makineye özel durum `.atolyem/machine.json` (izlenen iş, gönderim rezervasyonu,
  yazıcıdaki dosya adı, hazırlanan istek, son yedeğin günü) ve uygulamanın verdiği kayıt yedeği `backup/cloud.json`
  (`ArchiveStore.backup`: günde bir kez, değişmeyen içerik dosyaya dokunmaz). Veritabanı yoktur; baskılar, makaralar, projeler,
  sürümler, model geri bildirimi ve öneriler uygulamanın kayıt dosyasındadır; model kataloğu uygulamanın Mac'teki dosyasıdır. Kurallar
  `FilamentRules` ve `CatalogRules`'tadır ve `ArchiveStore` gibi çağıranın verdiği listelere
  (işler, sürümler) karşı çalışıp yazılacak kaydı döndürür.
- Sınıflandırmalar (`PrintJob.reviewableStates`, `Verdict`) `AtolyemKitTests`'te sabitlenir.
- MakerWorld doğrulaması ve Bambu Studio yolu yalnız `ExternalLinks`'te tanımlıdır.

## Güvenlik sınırları

- Arşiv (`Archive/`) ağ kullanmaz. Yazıcıdan arşive yalnız süzülmüş `PrinterReport`
  `ArchiveStore.observe` ile gelir; seri `[A-Za-z0-9]{8,32}` değilse reddedilir.
- 3MF içe aktarma `ThreeMF.validate`'ten geçer: ZIP merkez dizini okunur; mutlak yol, `..`, ters bölü, sembolik
  bağlantı, şifreli girdi, yinelenen ad, 10.000 girdi, 512 MB dosya, 2 GB açılım ve 500 kat oran sınırı vardır;
  her girdi açılıp CRC32'si karşılaştırılır. Dosya diske açılmaz. Arşivin `.atolyem/` klasörü 0700, `machine.json` 0600'dür.
- Yazıcı istemcisi (`PrinterMonitor`) yalnız `PrinterAddress`'in kabul ettiği özel IPv4 adresinin 8883 portuna
  bağlanır. Sertifika pin'i TLS el sıkışmasında denetlenir; MQTT kimlik bilgisi ancak pin tuttuktan sonra gider.
- Pin'i ilk eşleme (`PrinterCertificate.inspect`) verir: sertifika `PrinterTrust.bambuRoots`'a bağlanmıyorsa ya da CN'i
  seri numarası değilse eşleme reddedilir. Kökler Bambu Studio'nun `printer.cer`'inden alınır; değişirse
  `docs/a1-protokol.md` güncellenir. İstemci
  yalnız `device/<seri>/report`'a abone olur. Mesaj sınırı 1 MB.
- Yazıcıya giden komutlar kapalı `PrinterCommand` enum'udur. Baskı komutlarına ek olarak yalnız A1'in kendi ışığı elle açılıp kapatılabilir. Tek otomasyon istisnası, varsayılanı açık olan Otomatik aydınlatma seçiliyken baskı kamerası açıkken gece veya yerel görüntü karanlıksa ışığı açmak ve baskı bitince yalnız bu şekilde açıldığı onaylanan ışığı kapatmaktır. Önceden açık ışık korunur, elle müdahale o baskı için otomasyonu durdurur.
  `MQTTPacket.publish` yalnız onu `device/<seri>/request`'e kodlar. Tek ek PUBLISH, abonelikten sonra bir kez giden
  ve yazıcıda hiçbir şeyi değiştirmeyen tam durum isteğidir (`MQTTPacket.pushAll`). Genel amaçlı publish, G-code, sıcaklık, fan,
  başka ışık otomasyonu ve firmware komutu eklenmez; küme `PrinterCommandTests`'te sabitlenir. `PrinterMonitor.send` CONNACK'ten
  önce komut göndermez. A1 PUBACK göndermediği için komut QoS 0'dır; onay aynı `sequence_id`'li yankıdan ya da
  beklenen baskı durumundan okunur. Işık için hedefi bildiren yeni rapor gerekir. Onay gelmezse komut tekrarlanmaz.
- Dosya aktarımı `PrinterFileTransfer` arkasındadır (`FTPSClient`: implicit TLS 990, kullanıcı `bblp`, aynı pin
  iki kanalda da). Veri kanalı PASV'deki adrese değil kontrol kanalının adresine açılır. Yüklenen ad
  `PrinterAddress.validateFileName`'den, indirilen yol `validateRemotePath`'ten geçer; indirme 512 MB'ta kesilir ve
  yalnız `.atolyem` altındaki geçici dosyaya yazılır, `ArchiveStore.archivePrinted` onu `ThreeMF.validate`'ten
  geçirip siler. A1'de ölçülen değerler (aktarım seçimi, `url` biçimi, `bed_type`, basılan dosyanın aday yolları)
  yalnız `PrinterProtocolValues`'tadır; ölçümlerin kendisi `docs/a1-protokol.md`'dedir.
- Kamera (`PrinterCamera`) aynı özel IPv4'ün 6000 portuna aynı pin'le bağlanır; erişim kodu pin tuttuktan sonra giriş
  paketinde gider. Yazıcıya kameradan hiçbir komut gitmez; kare 4 MB'ı aşan başlık akışı bitirir.
- `ExternalLinks.makerWorldCover` yalnız MakerWorld'ün HTTPS görsel hostlarını kabul eder; uygulamanın liste görseli
  isteği bu süzgeçten geçer.
- Testler gerçek yazıcıya bağlanmaz; loopback TLS ve geçici klasör kullanır.

## İşe başlamadan önce oku

| İş | Oku |
|---|---|
| İş kuralı (filament, katalog, baskı kaydı, yapı kuralları) | `docs/memory-bank/filament-inventory.md` |
| Yazıcı istemcisi, MQTT/FTPS, protokol değerleri | `docs/a1-protokol.md` |

Bu tablonun her satırı `.claude/rule_gate.json`'da tetikleyicisiyle yazılıdır; belge Read ile açılmadan ilgili araç
çağrısı reddedilir. Tabloya satır eklenince kapıya da kural eklenir.

## Memory bank ve iş kuralı referansları

Referans verilen davranış değişirse
belgedeki kural, gerekçe ve kabul testi eşleştirmesi aynı değişiklikte güncellenir. Ayrıntı memory bank’te tek kopya
tutulur; kodda `// İş kuralı: docs/memory-bank/... (kural kimliği).` biçiminde tek satırlık referans bırakılır.
Yorumlar için base `~/.claude/standards/code-comment-standard.md` geçerlidir.
