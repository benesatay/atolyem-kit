# Makara envanteri — iş kuralları

Karar kaynağı: 23 Ekim 2026 kullanıcı tercihi (gram takibi: 22 Kasım 2026, FI-07); fiziksel makara bilgisi baskılardan bağımsız tutulmalıdır. Uygulamanın pencere/erteleme sözleşmesi `atolyem` reposundaki `filament-feedback.md` belgesindedir; burada tekrar edilmez.

## FI-01 — Fiziksel makara, baskının alt kaydı değildir

Makara ekleme ve renk/durum düzenleme baskı kimliği istememelidir. Bağımsız kayıt renksiz de olabilir. Bitmiş baskının kontrolünün beklemesi bağımsız envanter güncellemesini zorunlu olarak o baskı formuna yönlendirmemelidir. Kullanım ilişkileri ve geçmiş beğeniler bu güncellemeden etkilenmez.

Gerekçe: bir makara baskı yapılmadan da edinilebilir, bitebilir veya bilgisi düzeltilebilir. Baskı geçmişiyle mevcut stok aynı bilgi değildir.
Semboller: `FilamentRules.validated`, `FilamentRules.validateEdit`.
Kabul: `FilamentLifecycleTests.testInventoryCanBeMaintainedWithoutPrintOrColor`, `testAnsweredCheckIsNotAnsweredAgainAndLaterStockCorrectionStays`.

## FI-02 — Bağımsızlık, devam eden gönderim güvenliğini kaldırmaz

Gönderim sonucu beklenen veya aktif baskıda kullanılan makaranın durum değişikliği korunur. Bitmiş baskının yanıtlanmamış kontrolü tek başına aktif baskı sayılmaz. Kullanılmış makaranın ürün kimliğini başka bir ürün gibi değiştirmek yerine yeni fiziksel makara kaydı gerekir.

Gerekçe: bağımsız envanter düzenlemesi, devam eden gönderimin seçtiği ürünü veya kullanılabilirlik varsayımını geriye dönük değiştirmemelidir.
Gönderim rezervasyonu uygulamanın kayıt dosyasında `sent` durumlu bir iştir; seçilen makaralar o andan `pending` olur. Kurallar kayıt dosyasındaki güncel iş listesine karşı denetlenir.

Semboller: `FilamentRules.isBusy`, `isUsed`, `validateEdit`, `validateDelete`, `assign`, `ArchiveStore.reserveSend`.
Kabul: `FilamentLifecycleTests.testBusySpoolCannotBeReusedOrChangedAndSeparateSpoolsOfSameProfileStayIndependent`, `PreparationReviewTests.testPendingSendCannotBeRepeatedOrItsSpoolDeletedAndIsConsumedByObservation`.

## FI-03 — Yanıtlanmış kontrol yeniden yanıtlanmaz

Bir baskının makara kontrolü bir kez yanıtlanır; ikinci yanıt reddedilir. Yanıt, iş ve makaralar tek yazımda kaydedilir; eksik yanıt hiçbir şey yazmaz.

Gerekçe: eski bir ekrandan gelen ikinci yanıt, kullanıcının daha sonra düzelttiği makara durumunun üstüne yazmamalıdır.
Sembol: `FilamentRules.answer`.
Kabul: `FilamentLifecycleTests.testAnsweredCheckIsNotAnsweredAgainAndLaterStockCorrectionStays`, `testMissingColorIsRequiredEvenWhenSpoolIsEmptyAndNothingIsWrittenPartially`.

Bakım tetikleyicisi: bu belgeyi referanslayan envanter API'lerinin davranışı değişirse ilgili FI kuralı, gerekçesi ve kabul testi aynı değişiklikte gözden geçirilir. Referanslar sembol adıdır; satır numarası değildir.

## FI-04 — Ürün ve renk grupları mevcut kayıtları taşımamalıdır

Ürün/renk görünümü aynı kimlikli fiziksel makaraların üzerinde türetilir; baskının makara bağlantıları (`PrintJob.filaments`) aynı kimlikte kalır. Çok renkli görünüm bir renk tahmini değildir; kullanıcı seçer. Eski profil ayrımları gruplama uğruna üzerine yazılmaz.

Makaraların ve baskıların kaynağı uygulamanın kayıt dosyasıdır (arşivde `.atolyem/records.json`; `atolyem` reposundaki `filament-products.md`, FG-03 ve FG-07); başka kopyaları tutulmaz. Yazıcıdaki dosya adları makinede, arşivin `.atolyem/machine.json`'ında kalır.

Gerekçe: görünümü sadeleştirmek stok birleştirme değildir; eski baskının hangi makaradan basıldığı kaybolmamalıdır.
Semboller: `FilamentProductGroup`, `FilamentColorGroup`, `ArchiveStore.jobFile`.
Kabul: `FilamentGroupingTests.testColorsAndDuplicatePhysicalSpoolsKeepSeparateIdentityAndStatus`, `testMixedProfilesAreNeverSilentlyChosenAsACommonProfile`, `ArchiveStoreTests.testMachineStateIsPrivateAndSurvivesRestart`. Uygulama tarafındaki kararların kaynağı `atolyem` reposundaki `filament-products.md`'dir. FI bakım tetikleyicisi bu madde için de geçerlidir.

## FI-05 — Baskının makarası yazıcının bildirdiğinden önerilir

A1'de AMS yoktur; her baskıda tek dış makara takılıdır. İş başlarken yazıcının bildirdiği `vt_tray` (`tray_type`, `tray_color`, `tray_info_idx`, `tray_sub_brands`) işe bir kez kaydedilir; baskı sürerken gelen farklı değer üstüne yazılmaz. Baskı sonrası kontrolde aday makaralar Studio profil kimliği (`tray_info_idx`) aynı olan kullanılabilir kayıtlardır; birden çoksa renk kodu tutanlar öne alınır. Tek aday kalırsa sorulmaz; baskı bitince o makara işe kendiliğinden bağlanır (FI-07). Birden çoksa yalnız adaylar arasından seçilir. Kayıt yoksa (eski iş, yazıcı bildirmedi) ya da hiçbir kayıt tutmuyorsa kullanılabilir makaralardan biri seçilir. Makarası bağlanmamış işte seçim ve Bitti/Bitmedi yanıtı tek yazımla kaydedilir.

Gerekçe: yazıcı makarayı kendisi algılamaz, değer kullanıcının yazıcıya ya da Studio'ya girdiği ayardır; aynı profil kimliği birden çok ürüne karşılık gelebilir (GFL99: Porima PLA, Smart PLA, xPLA). Bütün makaraları listelemek tek makaralı yazıcıda gereksiz seçim yükler.
Semboller: `ArchiveStore.observe`, `FilamentRules.answer`, `FilamentRules.consume`, `PrinterSpool.candidates`.
Kabul: `FilamentLifecycleTests.testJobKeepsTheSpoolReportedAtStart`, `testUnassignedJobAnswerBindsSpoolAndCheckInOneStep`, `testReportedSpoolProfileSelectsCandidatesAndColorNarrowsThem`.

## FI-06 — Hatırlanmayan makara bilinmiyor kalır

22 Kasım 2026 kullanıcı kararı: eski bir baskının makarasını hatırlamayan kullanıcı kontrolü kalıcı kapatabilir; yanlış veri girmek istemiyor. Kapatılan baskı bir daha sorulmaz (`filamentCheckPending` kapanır). Makarası bağlanmamış işe makara bağlanmaz; gönderimde bağlanmış makara bağlı kalır, yanıtı `unknown` olur ve rengi, durumu yazılmaz. Gönderimde ayrılan (`pending`) makara, başka bir süren ya da kontrol bekleyen baskının makarası değilse ayrılmadan önceki haline, kullanılabilir duruma döner. Kapatma yanıt sayılır; kapatılan kontrol sonradan yanıtlanamaz.

Gerekçe: tahminle seçilen makara stok kaydını bozar; "Sonra" ise baskıyı her açılışta yeniden sorar. Ayrılmış makara kapatma sonrası `pending` kalsaydı hiçbir baskıya bağlanamaz, durumu da değiştirilemezdi. Kapatılan baskıdan gram düşülmez (FI-07).
Semboller: `FilamentRules.dismiss`, `JobFilament.unknownResult`.
Kabul: `FilamentLifecycleTests.testDismissedUnassignedCheckBindsNoSpoolAndIsNotAskedAgain`, `testDismissedSentSpoolIsReleasedWithoutAnAnswer`.

## FI-07 — Makaranın kalan gramı baskı bitince düşülür

22 Kasım 2026 kullanıcı kararı (23 Ekim'deki "her baskıdan sonra sor" kararının yerini alır): her baskıdan sonra makara sorusu sorulmaz; uygulama her makaranın kalan gramını kendisi tutar. Yeni makara 1000 g ile başlar; kalan Filamentlerim'de elle düzeltilir, elle girilen değer yaklaşık işaretini kaldırır.

Baskı bitince (FINISH) dilimdeki gram (tablanın yuva gramları, yoksa tablanın gramı) işin makarasından düşülür. Durdurulan ya da iptal edilen baskıda gram, yazıcının son bildirdiği ilerlemeyle (katman oranı, yoksa yüzde) orantılı düşülür; ilerleme ya da gram bilinmiyorsa düşülmez ve kalan yaklaşık işaretlenir. Birden çok makara bağlı işte gram bölüştürülemez; düşülmez, kalanlar yaklaşık işaretlenir. Makara bilinmiyorsa tek aday kendiliğinden bağlanır (FI-05); aday yoksa ya da birden çoksa kontrol açık kalır ve sorulur. Kalan 50 g'ın altına düşerse (eksiye düşen 0'a çekilir ve yaklaşık işaretlenir) kontrol açık kalır ve Bitti/Bitmedi sorulur; aksi halde kontrol yanıtsız kapanır, makara kullanılabilir olur.

Düşüm iş kaydına `filamentConsumed` ile yazılır ve iş, makaralar tek yazımda kaydedilir; aynı iş ikinci kez düşülmez. Sonradan yanıtlanan kontrolde (makara sonradan seçildi) gram düşülmez, kalan yaklaşık işaretlenir; Bitti yanıtı kalanı 0 yapar.

Gerekçe: tek makaralı A1'de makara ve gram baskıdan bellidir; her baskıdan sonra aynı soruyu sormak yük, kullanıcının bilmediği bir şeyi değil bildiğimizi soruyor. Soru yalnız makara bilinmediğinde ya da bitmek üzereyken anlamlıdır. İlerleme oranı sarf edilen filamentin tahminidir (ilk katmanlar daha ağır olabilir); bu yüzden yarım kalan baskıda ilerleme yoksa sayı uydurulmaz.
Semboller: `FilamentRules.consume`, `FilamentRules.slicedGrams`, `FilamentRules.lowGrams`, `PrintJob.filamentConsumed`, `Filament.remaining`, `Filament.remainingApprox`, `PrinterReport.progress`.
Kabul: `FilamentLifecycleTests.testFinishedPrintDeductsSlicedGramsOnceAndClosesTheCheck`, `testReportedSpoolIsBoundWithoutAQuestionWhenOnlyOneMatches`, `testUnknownOrAmbiguousSpoolStillAsksAndLaterAnswerMarksRemainingApproximate`, `testLowOrNegativeRemainingKeepsTheCheckOpenAndEmptyAnswerZeroesIt`, `testStoppedPrintIsProratedByProgressOrLeftApproximate`, `testRecordsWrittenBeforeGramTrackingStillDecode`, `testSlicedGramsComeFromThePlateSlotsOrThePlateTotal`.

## FI-08 — Yazıcı filamentin bittiğini bildirirse makara biter

Baskı sürerken yazıcı dış makaranın bittiğini bildirirse (`print_error` `0x03008015` "filament on external spool has run out" ya da `0x07FF8011` "External filament has run out") bu, aynı koşu için işe not edilir. Baskı sona erince makara `empty` olur, kalanı 0 yazılır ve kontrol sorulmadan kapanır.

Kaynak: Bambu HMS hata metin tablosu, ha-bambulab `pybambu/hms_error_text/hms_en.json.gz` (Bambu'nun HMS listesinin kopyası). Kodlar gerçek A1'de ölçülmedi; ilk bitişte yazıcının bildirdiği kod bu listeyle karşılaştırılmalıdır.
Gerekçe: bitişi yazıcı biliyorsa kullanıcıya sormak gereksizdir; hata baskı sürerken gelir ve baskı durdurulup bitirilince kaybolabilir, bu yüzden aynı koşu için saklanır.
Semboller: `PrinterReport.runoutErrors`, `PrinterReport.isFilamentRunout`, `ArchiveStore.observe`, `FilamentRules.consume`.
Kabul: `FilamentLifecycleTests.testRunoutDuringPrintMarksTheSpoolEmptyWithoutAQuestion`.
