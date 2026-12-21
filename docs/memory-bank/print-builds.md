# İşler, tablalar ve baskı denemeleri

Yapı: proje → iş (`PrintBuild`) → tabla (`BuildPlate`) → baskı denemesi (`PrintJob`). İş, bir projenin aynı modelinden
basılması gereken tablaların tamamıdır; deneme yazıcıda gözlenen her baskıdır. Uygulamanın ekran kararları atolyem reposunun
memory bank'indeki baskı değerlendirmesi belgesindedir (FB-01, FB-02).

## PB-01 — Aynı modelin tablası açık işe katılır

Aynı projenin aynı modelinden (`ArchiveVersion.design`; bilinmeyen taraf her modelle uyuşur) hazırlanan her tabla en yeni işe
katılır. Aynı parçalı tabla aynı tabladır (güncelleme ya da yeniden deneme); aynı adlı tablanın parçaları güncellenir; yeni parçalı
tabla sona eklenir. Ayrı bir kaynak dosyadan hazırlanan tek tablalık güncelleme de projenin işinde kalır, ayrı işe sıçramaz.
Tamamlanmış işe yalnız yeni parçalar katılır; aynı tablaların baskısı yeni kopya açar. O işte henüz basılmamış, en az iki tablalı
ve işin bütün tablalarını taşıyan (tabla sayısı işinkinden az olmayan) sürüm, parçası değişse de yeni kopya açar. Gönderimde
soru sorulmaz (`BuildIntent.automatic`); biten işin bir tablasını yeniden basmak iş ekranında o tablanın satırındaki açık eylemle
yapılır (`BuildIntent.build`).

Gerekçe: kullanıcı kararı, güncelleme işin içinde kalmalı, ayrı işe taşmamalı. Çok tablalı bir modelde bir tabla ayrı kaynaktan
hazırlandı ve ayrı iş gibi göründü. Kullanıcı kararı (2026-11-22): onay ekranındaki "Bütün tablaları basılmış iş: Yeni kopya başlat / Bu işte
yeniden bas" sorusu anlaşılmadı ve istenmedi; uygulama kararı kendisi verir. Bir lambanın bütün tablaları basıldıktan sonra yeni
sürümle yeni lamba basılacaktı. Tek tablalık sürüm kısmi güncellemeden ayırt edilemez; yeni parçası işe katılır.
Sorumlu semboller: `ArchiveStore.linkBuild`, `BuildRules.candidate`.
Kabul: `PrintBuildTests.testHistoryReconcilesIntoOneBuildAndIsIdempotent`, `testCompletedBuildStartsNewCopyUnlessChosenOrPartialUpdateArrives`;
atolyem reposunda `PrintControlModelTests` (yeniden baskı ve kendiliğinden gönderim).

## PB-02 — Tabla parçalarıyla tanınır, nesne adı kayda girmez

Tablanın kimliği nesne adı × adet listesinin özetidir (`PlateParts.fingerprint`): kaynağın `model_settings.config`'i ve dilimin
`slice_info.config`'i aynı adları taşır. Atlanan nesne sayılmaz. Kayıt dosyasına yalnız özet ve Studio'daki tabla adı yazılır;
nesne adı, dosya adı ve yol yazılmaz.

Gerekçe: yazıcıdan alınan dosyada tabla numarası kaynaktakiyle aynı olmayabilir (ayrı kaynaktan tek tablalık dilim 1 numarasını
taşır); parça listesi her iki dosyada da ölçülerek aynı çıktı (8 tablalı bir modelin sürümleri).
Kabul: `PrintBuildTests.testPartsAreReadFromSourceAndSliceAlike`.

## PB-03 — Kanıtlanamayan tabla bir kez sorulur

Planlı işte parçaları hiçbir tablaya uymayan yazıcı dosyası yeni tabla açmaz; işe tablasız bağlanır ve iş ekranında bir kez
"Bu baskı hangi tablaydı?" diye sorulur (`BuildRules.assign`). Her bitişte sorulmaz. Plansız işte (kaynağı olmayan yazıcı
dosyaları) yeni parçalar tabla olarak eklenir.

Kabul: `PrintBuildTests.testUnprovenPlateIsAskedOnceAndChangedPlateNeedsReprint`.

## PB-04 — Tabla aynı içerikle biten denemeyle tamamlanır

Tabla, parça özeti tablanınkiyle aynı ve FINISH olan bir denemeyle tamamlanır. İçeriği değişen tablanın eski denemeleri onu
tamamlamaz. Durum metinle de verilir: Tamamlandı, Basılıyor, Duraklatıldı, İptal edildi, Başarısız, Bekliyor. Hazırlık ve
gönderim kaydı deneme değildir.

Sorumlu semboller: `BuildRules.status`, `BuildProgress`, `PrintJob.isAttempt`.

## PB-05 — Beğeni işe bir kez sorulur; nihai sürüm ayrıdır

İşe bağlı deneme tek başına değerlendirilmez (`PrintJob.awaitsReview`); iş bütün tablaları basılınca bir kez değerlendirilir
(`BuildRules.review`). Nihai sürüm beğeniden ayrı bir sürüm işlemidir ve yalnız basılıp biten sürüme verilir (`ArchiveStore.setFinal`).
Eski baskılar işe bağlanırken (`ArchiveStore.reconcileBuilds`, tekrar çağrılınca değişiklik yok) tek tek verilmiş sonuçlar
aynıysa işin beğenisi olur (hepsi nihai → beğenildi, hepsi revize → beğenilmedi); karışıksa sorulur. Başarısız deneme beğeniyi
belirlemez.

Gerekçe: kullanıcı kararı, beğeni iş başına bir kez sorulur. Çok tablalı işte her tabla bitişinde sorulan beğeni anlamsızdı.
Kabul: `PrintBuildTests.testAgreeingOldVerdictsBecomeTheBuildVerdict`, `testFinalVersionNeedsAFinishedPrint`,
`ArchiveStoreTests.testSentVersionBecomesFirstMatchingJob`.

## PB-06 — Yalnız hiç basılmamış sürüm silinir

Sürüm, hazırlık dışında hiçbir kayıt ona bağlı değilse silinir: klasörü ve başka sürümün kullanmadığı kaynak kopyaları gider,
hazırlık kayıtları kayıt dosyasından silinir. Basılmış ya da gönderilmiş sürüm silinmez. Sürüm kaydı güvenilmez girdidir: `project` ve `variant` tek klasör bileşeni olmalı, silinen klasör `projects/<proje>/outputs/atolyem` altında kalmalı ve içindeki `version.json` aynı sürüm kimliğini taşımalıdır; değilse silinmez.

Gerekçe: kullanıcı kararı, gereksiz kopya tutulmaz; örnek: çok tablalı bir işte hiç basılmayan ikinci malzeme kopyası.
Sorumlu semboller: `ArchiveStore.removeVersion`.
Kabul: `PrintBuildTests.testOnlyUnprintedVersionIsRemovedWithItsOwnInputs`, `testRemoveRefusesFoldersOutsideTheVersionOutputs`, `testRemoveRefusesAFolderWhoseVersionFileHasAnotherID`.

## PB-07 — Sürümler işlerine göre gruplanır

Sürüm listesi işe göre gruplanır: başlıkta proje, tamamlanan tabla sayısı ve durum; altında işin sürümleri tabla numarası
sırasıyla. Gönderilmiş ya da basılmış sürüm, işe bağlı son kaydının işine ve tablasına (`PrintJob.build_id`, `build_plate`)
düşer; birden çok işte basıldıysa son işte görünür. Hazırlık dışında kaydı olmayan sürüm aynı projenin aynı modelinin en yeni
işine (`BuildRules.candidate`) tablasız düşer ve grubun sonunda durur. Basılmış ama işe bağlanmamış sürüm ve işi olmayan
projenin sürümü grupsuz kalır; grupsuz sürümler listenin sonundadır. Gruplar sürümlerin geldiği sırayla (en yeni önce) dizilir.

Gerekçe: kullanıcı kararı, aynı işin parçası olan sürümler grup olarak görünür; 8 tablalı bir model tek iştir.
Sorumlu semboller: `BuildRules.groups`, `VersionGroup`.
Kabul: `PrintBuildTests.testVersionsGroupByTheirBuildInPlateOrder`; atolyem reposunda `VersionsViewModelTests`
(`testVersionsAreGroupedUnderTheirBuild`).

## PB-08 — Hazırlanan sürüm yalnız dilimli dosyayı taşır

Uygulamada hazırlanan sürümün arşiv klasöründe kaynak model kopyası olmaz: `<sürüm>.gcode.3mf`, `version.json` ve `preparation/`
vardır; `sha256` ile `sliced_sha256` aynı özettir (`ArchiveStore.importPreparedVersion`, model yolu almaz). Dilimli dosya yalnız
dilimlenen plakanın nesnelerini taşır (ölçüm: 27 plakalı kaynaktan plaka 14 dilimlenince diğer 26 plakanın `model_settings.config`
kaydı boş kalır), bu yüzden kaynak planı (`sourcePlan`) yoktur ve iş tablayı parça özetiyle ekler ya da bir kez sorar (PB-03).
Gönderim doğrulaması, makara eşleşmesi ve önizleme dilimli dosyadan çalışır. MakerWorld bağlantısı `version.source`'a yazılır;
bağlantısız yerel dosyada elle verilen model sayfası da sürümün kaynağı olur, reçete yerel kalır (`recipe.isLocal`).

Gerekçe: kullanıcı kararı, model kopyası tekrarlanmaz; 27 plakalı kaynak her sürümde ~5 MB kopyalanıyordu. Ayrıca kaynak planı
parça özeti tutmayan her tablayı işe yeni tabla olarak ekler (`merge`); gruplanmış tablalarla çalışan işte aynı parçalar çift sayılır.
Sorumlu semboller: `ArchiveStore.importPreparedVersion`, `ArchiveStore.sourcePlan`.
Kabul: `PreparationReviewTests.testPreparedImportKeepsOnlyTheSlicedFileAndRecordsTheModelLink`; atolyem reposunda
`PreparationViewModelTests.testLocalFileRecordsTheGivenModelLinkAndVariantName`.

## PB-09 — Proje ilk sürümüyle açılır; yalnız sürümsüz proje silinir

Yeni proje arşivde ilk sürümüyle aynı adımda açılır; sürüm yazılamazsa ya da proje ile sürüm kayıt dosyasına yazılamazsa
klasör geri alınır. Ajanın verdiği yeni proje adı var olan bir projenin adıyla aynı kimliğe düşüyorsa çağrı reddedilir ve o projenin
kimliği istenir; `_2`, `_3` açılmaz. Sürümü olmayan proje kullanıcı onayıyla silinir: proje kaydı ve arşivdeki klasör
birlikte gider. Klasörde manifest, boş klasörler ve `.DS_Store` dışında dosya varsa klasör silinmez. Kaydı listeden düşen
projenin boş klasörünü uygulama kaldırır (`removeUnlistedEmptyProjects`); proje adı yalnız kayıtta olduğundan boş iskelet kayıpsızdır.

Gerekçe: kayıtlar Firebase'deyken başarısız hazırlıklar arşivde ve bulutta boş proje bıraktı (bir projeden 4,
başka birinden 7 boş kopya); klasör adı kaydın kimliği olduğundan elle silinemiyordu.
Sorumlu semboller: `ArchiveStore.createProject(id:title:firstVersion:)`, `ArchiveStore.removeEmptyProject`,
`ArchiveStore.removeUnlistedEmptyProjects`.
Kabul: `ProjectLifecycleTests`; atolyem reposunda `AgentCommandsTests` (`testNewProjectTitleMatchingAnExistingProjectIsRejected`,
`testCleanupRemovesDraftsWithoutConfirmation`), `VersionsViewModelTests` (`testEmptyProjectIsDeletedAfterConfirmation`).

## PB-10 — Ajan basılmamış kaydı onaysız temizler; temizlik geri alınır

Ajan tek çağrıda (`cleanup`, en fazla `CleanupRules.itemLimit` kayıt) hiç gönderilmemiş ve basılmamış sürümleri ve baskısı,
işi ve kalan sürümü olmayan projeleri onay sormadan siler. Biri izinli değilse hiçbiri silinmez ve nedenler döner. Basılmış ya da
gönderilmiş sürüm ve işi olan proje onaysız silinmez; kullanıcı onaylı silme PB-06 ve PB-09'daki gibi kalır. Silinen kayıtlar ve
sürümlerin hazırlık kayıtları kayıt dosyasında bir temizlik kaydında (`cleanups`) tutulur, dosyalar arşivin `.atolyem/trash`
klasörüne taşınır. Temizlik 30 gün uygulamadan geri alınır: kayıtlar kayıt dosyasına geri yazılır, dosyalar çöpten yerine konur.
Temizlikten sonra aynı numarayla açılan sürüm ya da yeniden açılan proje geri almayı durdurur. Süresi dolan temizlik geri
alınmaz ve temizlik kaydını uygulama siler; çöpteki dosyaları süreden `CleanupRules.purgeGrace` (7 gün) sonra siler: son gün geri
alınıp dosyaları yerine konamayan temizliği sonraki eşleme (`CleanupRules.reconcile`) yine yerine koyabilsin diye. Bu pay
Firebase döneminde son gün telefondan geri alınan temizliği kapalı kalan Mac'in yerine koyabilmesi için konmuştu. Çöp girdisi yalnız bütün kayıtları listedeyse geri konur; aynı
adla yeniden açılan proje süresi dolan girdiyi geri getirmez.

Gerekçe: kullanıcı kararı (2026-12-05, kayıtlar Firebase'deyken), sürümler otomatik silinir ve kayıtlarla eşit kalır; bir temizlikte 9 boş proje
ve 5 deneme sürümü için 14 ayrı onay gerekti. Onaysız silme geri alınabilir olmalı; sürüm numarası klasör adından türediği için
çöpteki sürümün numarası yeniden verilebilir, geri alma o yüzden çakışmayı denetler.
Sorumlu semboller: `CleanupRules.plan`, `CleanupRules.validateRestore`, `CleanupRules.reconcile`, `ArchiveStore.trash`,
`ArchiveStore.restoreTrash`.
Kabul: `CleanupTests`; atolyem reposunda `AgentCommandsTests` (`testCleanupRemovesDraftsWithoutConfirmation`,
`testCleanupRefusesPrintedVersion`), `VersionsViewModelTests` (`testAgentCleanupIsUndone`).

## PB-11 — Baskı sonucu denemeye ve dilimdeki tablaya aittir

Yerel sonuç yalnız sürüme bağlı ve sona ermiş denemeden okunur. Projenin `diagnostics/print_results/<deneme>.json`
kaydındaki deneme ve sürüm kimlikleri eşleşmelidir. Uygulamadan gönderilen baskıda makara kayıtları tek bir pozitif
tabla numarası veriyorsa sonuç o tablaya ait olmalıdır. İş planındaki sıra (`build_plate`) dilimin numarasından farklı
olabilir. Yazıcıdan alınan ya da sonradan bağlanan baskının makara kaydına 1 yazılabildiğinden bu kayıttan tabla
çıkarılmaz. Eski makarasız gönderimlerde makaranın sonradan bağlanıp bağlanmadığı kayıttan ayırt edilemez.

Doğrulanmış sonuç, gözlem, deney ve bilinmeyenler ayrı tutulur. İsteğe bağlı kalibrasyon ölçümü ancak marka, malzeme,
renk, yazıcı, profil ve nozul çapı ile anlamlıdır. Ölçüm ürünün üretici bilgisini değiştirmez.

Sorumlu semboller: `ArchiveStore.printLesson`, `PrintJob.sentPlate`, `PrintLesson`, `PrintCalibration`.
Kabul: `PrintLessonTests` (deneme, sürüm ve tabla eşleşmesi, kalibrasyon bağlamı, arşiv sınırları).

## PB-12 — Varyantın yalnız son basılan sürümü saklanır

Birim proje × varyanttır. Varyantın en son biten (FINISH, `ended`'i en geç) baskısının sürümü arşivde ve Git'te kalır. Ondan
küçük numaralı sürümler, basılmış olsun olmasın, silinir; baskı geçmişi (işler, tüketim, değerlendirme, makara) kayıt dosyasında
kalır ve sürümü olmayan iş kendi proje, varyant ve numarasıyla görünür. Yarıda kalan, başarısız ya da iptal edilen baskı ve
gönderim yerini almaz. Son basılandan büyük numaralı sürümler (sonradan açılan taslaklar ya da daha önce basılıp yeniden
basılmayanlar) silinmez, Mac'te kalır ve Git'e girmez. Kullanıcının Sakla işaretlediği (`ArchiveVersion.keep`) ve nihai sürüm
silinmez, Git'e girer. Süren baskısı ya da gönderimi olan sürüm silinmez. Hiç bitmiş baskısı olmayan varyantın sürümleri
silinmez.

Git'e hangi sürüm klasörünün gireceği arşivin kök `.gitignore`'undaki yönetilen bloktur: bütün `outputs/atolyem/*/` klasörleri
dışarıda, saklananlar `!` ile içeridedir (`ArchiveStore.writeGitRules`). Silme ancak yerini alan sürümün dosyaları Git'e
commit'lenip origin'e gönderildiyse yapılır (uygulama denetler); değilse silinmez ve günlüğe yazılır. Silme PB-10'daki geri
alınabilir çöpten geçer; temizlik `Cleanup.supersededBy` taşır, sürümler ona Sakla işaretiyle girer ki geri alınan sürüm
yeniden silinmesin. Tek temizlik `CleanupRules` sınırlarını aşmaz, kalanı sonraki çalışmaya kalır. PB-06 ve PB-10'un "basılmış
sürüm silinmez" sınırı kullanıcının ve ajanın elle silmesi içindir; bu kural onların yerine geçmez.

Gerekçe: kullanıcı kararı (2026-12-21), yalnız son basılan sürüm saklanır; arşivde 77 sürümün 37'si hiç gönderilmemiş, eski ara
sürümler Git'i büyütüyordu. Yerini alan dosya Git'e ulaşmadan eskisi silinirse elde basılabilir hiçbir kopya kalmaz.
Sorumlu semboller: `RetentionRules.plan`, `RetentionRules.cleanup`, `RetentionRules.keeping`, `ArchiveStore.writeGitRules`,
`ArchiveStore.gitPath`.
Kabul: `RetentionTests`; atolyem reposunda `ArchiveRetentionTests`.

Bakım: adı geçen semboller ya da kurallar değişince belge ve testler aynı değişiklikte güncellenir.
