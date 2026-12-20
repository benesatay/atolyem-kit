# Dosya reddi ve aktarım bütünlüğü

## PD-01 — Dosya reddi, fiziksel arıza değildir

`0x05004003`, A1'in dosyayı ayrıştıramadığı için görevi reddettiği hata kodudur. Yalnız FAILED veya IDLE durumunda yeni ve doğrulanmış dosyayla tekrar denemeye adaydır; kullanıcı ayrı yeniden deneme teyidi vermelidir. Diğer hata kodları ve bu kodun aktif baskı durumunda görülmesi engel olarak kalır. Bu ayrım yazıcının uyarısını kapatmanın hata kodunu rapordan sildiği varsayımına dayanmamalıdır.

Gerekçe: ekrandan kapatılan görev hatası raporda kalabilir; bütün sıfır dışı kodları kalıcı arıza saymak yeni dosyayla denemeyi kilitler. Kod kaynağı Bambu Studio'nun yerel `hms_en_039.json` dosyasındaki ecode `05004003` açıklamasıdır. `PrinterReport.requiresFileRetryAcknowledgement`, `hasActiveError`, `PrinterReportTests.testFileParseRejectionNeedsRetryAcknowledgementOnlyWhileIdle` kuralı sabitler. Uygulama teyidi atlayamaz; yeni model metaverisi ve SD bütünlüğü ayrıca doğrulanır.

## PD-05 — Eşit boyut, eşit dosya kanıtı değildir

Yerel ve geri okunan dosyanın boyutu ile SHA-256 birlikte karşılaştırılır. Hem kesilmiş hem aynı boyutta bozulmuş kopya reddedilmelidir; pin ve boyut sınırları gevşetilmez.

Gerekçe: FTP sunucusu aktarımı tamamlanmış sayarken uygulama doğru paketin yazıldığını ayrı sınamalıdır. `PrinterFileVerification`, `PrinterFileVerificationTests` bu sözleşmeyi sabitler.

## PD-06 — Veri kanalı, son baytlar onaylanınca kapanır

STOR'un son bloğu yazıldıktan sonra veri bağlantısı, TCP gönderim tamponunda onay bekleyen bayt kalmayınca kapatılır; ardından kontrol kanalında 226 veya 250 beklenir. Kapanış öne çekilmez, yarım kapatmaya (`.finalMessage`) güvenilip `cancel` atlanmaz. Bağlantı hazır durumdan çıkarsa (oturum zaman aşımı) bekleme biter.

Gerekçe: Network.framework TLS'te yarım kapatma karşıya ulaşmaz; Network.framework ve OpenSSL sunucuları `cancel` gelene kadar dosya sonunu görmez, sunucu 226 vermez. Son yazımın `.contentProcessed` tamamlanması baytların karşıya ulaştığını söylemez: yavaş okuyan loopback sunucusunda bu noktadan sonra 170–730 ms boyunca onay bekleyen bayt ölçüldü. Gerçek A1'de son kısmi blok (55.919 bayt) SD'ye ulaşmadı. Loopback'te eski kapanış da tam aktarır; kayıp burada yeniden üretilemez, dosyanın bütünlüğünü PD-05 doğrulaması ayrıca kanıtlar. `FTPSClient` `closeAfterAcknowledgement`, `FTPSClientTests.testFinalPartialAndExactChunksReachServerBeforeCompletion` ve `testSlowReaderReceivesTailBeforeCompletion` bu sözleşmeyi korur.

Bakım: adı geçen semboller, hata kodu kaynağı veya aktarım sözleşmesi değişince belge ve testler aynı değişiklikte güncellenir. Uygulama gönderim akışının gerekçesi atolyem reposunun `docs/memory-bank/print-delivery.md` dosyasındadır.
