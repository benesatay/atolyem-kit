# Sürüm önizleme güvenliği — A-13

Kaynak önceliğinin kullanıcı gerekçesi uygulama reposunun `docs/memory-bank/version-previews.md` belgesindedir.

`ArchiveStore.versionPreview` için dosya arşiv sınırı içinde olmalı ve kayıtlı SHA ile eşleşmelidir. Yol ve özet arşiv kilidi içinde okunur; SHA hesabı ve PNG okuması kilit dışında yapılır, ardından kayıt yeniden okunur ve değiştiyse önizleme verilmez. Liste her satır için çağırdığından büyük dosyanın özeti diğer arşiv işlemlerini bekletmez. `ThreeMF.preview` mevcut `validate` denetimini kullanır; ZIP girdileri diske çıkarılmaz. Güvenlik kuralları önizleme amacıyla gevşetilmez. Seçilen PNG en çok 2 MB'tır; uygulama ImageIO ile çözümleyip küçültür. Bozuk/eksik dosyada uygulama yedek kapak ya da placeholder kullanabilir.

Çok tablada rastgele ilk tabla seçilmez. Genel thumbnail yoksa yalnız tek tabla görseli kabul edilir. Bu, sürümün içeriğine ait olmayan parçayı tüm model gibi sunmayı önler. `ThreeMFTests.testPreviewUsesGlobalOrSinglePlateAndValidatesArchive` genel/tek/çok tabla, eksik görsel ve güvensiz/bozuk arşivi sabitler. `testCoverIdentityRequiresExplicitModelURL` yanlış kaynak eşlemesini sınırlar.

Değişiklik tetikleyicisi: `ThreeMF.preview`, `ArchiveStore.versionPreview` veya `ExternalLinks.makerWorldModelID` sözleşmesi değiştiğinde bu gerekçe ve testler aynı PR'da güncellenir. Kit önizleme için ağa çıkmaz; görsel yalnız arşivdeki dosyadan okunur.

## 24 Ekim doğrulama notu

Tam kit koşularında mevcut `FTPSClientTests.testUploadsFileOverPinnedImplicitTLS` testinin sunucuda QUIT görülmeden assertion yapması aralıklı başarısızlık üretti. Önceki tam tekrarda 103 test temiz geçti; son eklenen SHA/eksik dosya ve boyut sınırı testleriyle 104 test yeniden çalıştırıldı. Bu değişiklik FTPS davranışını değiştirmez. Son koşunun sonucu PR açıklamasında kaydedilir.

## Plaka önizlemesi — A-54

Uygulamanın kararları ve ölçümleri uygulama reposunun memory bank'indeki `plate-previews.md` belgesindedir.

- `ThreeMF.platePreviews` her plakanın görüntüsü olarak yalnız `Metadata/plate_<n>.png`'yi okur. Ölçüldü (2026-11-22, zürafa lamba V6): bu dosyanın ve `plate_<n>_small.png`'nin ZIP tarihi dilim anıdır; `top_<n>.png`, `pick_<n>.png`, `plate_no_light_<n>.png` ve `Auxiliaries/.thumbnails/*` kaynak 3MF'ten kalmadır ve dilimden sonraki değişikliği göstermez. Görsel 2 MB'ı aşarsa ya da PNG değilse plaka görüntüsüz döner, plaka düşmez. Ad, süre, gram ve yuvalar `slice_info.config` ve `model_settings.config`'ten okunur; G-code açılmaz.
- `ThreeMF.toolpath` plaka G-code'unu `ZipArchive.stream` ile akış halinde açar (bellekte yalnız 64 KB'lık parça), CRC32'yi sonda denetler ve yalnız `; CHANGE_LAYER` ile `; EXECUTABLE_BLOCK_END` arasındaki pozitif ekstrüzyonlu hareketleri tutar. Nokta 6 bayttır (1/128 mm adımlı X/Y, genişlik, tür); yaylar en çok 0,03 mm sapmayla parçalanır. Spiral vazo ve nesne nesne baskıda katman yüksekliği `; Z_HEIGHT`'tan okunduğu için gerçek Z'den sapabilir.
- `ThreeMFTests.testPlatePreviewsUseSlicedPlateImageAndSliceInfo` ve `ToolpathTests` sözleşmeyi sabitler.

Değişiklik tetikleyicisi: `ThreeMF.platePreviews`, `ThreeMF.toolpath` ya da `Toolpath` düzeni değişince bu bölüm ve uygulamanın belgesi aynı PR'da güncellenir.

## Model önizlemesi — A-69

Uygulamanın kararları uygulama reposunun memory bank'indeki `model-preview.md` belgesindedir.

- `ThreeMF.modelScene` Studio'nun "Hazırla" görünümünü kurar: kök `3D/3dmodel.model`'in `<build>` öğeleri, bileşenlerle bağlanan
  `3D/Objects/*.model` ağları ve 3MF dönüşümleri (12 sayı, satır vektörü; bileşeninki öğeninkinden önce). Ağ dosyası `ModelXML` ile
  bayt bayt taranır (DTD ve varlık tanımı çözülmez, ZIP girdisi diske açılmaz); toplam 8 milyon üçgeni aşan dosya reddedilir.
  Ölçüldü (2026-12-08, release): 600 bin üçgenlik bir model 0,64 sn.
- Tabla: aynı nesnenin k'ıncı `<build>` öğesi k'ıncı örnektir; tablası `model_settings.config`'in `model_instance`'ından (`object_id`,
  `instance_id`) okunur, yazılmamışsa konumundan bulunur. Studio tablaları tek düzlemde ızgaraya dizer: aralık tabla boyunun 1,2 katı,
  sütun ⌈√tabla sayısı⌉, satırlar −y yönünde. Ölçüldü (zürafa tüm plakalar V6, 3 tabla): 2. tablanın nesnesi x = 435,2, 3.'nün y = −179,2.
  Koordinatlar tablanın köşesine göre döner. `model_settings.config`'i olmayan düz 3MF tablanın ortasına ve yüzeyine oturtulur.
- Filament yuvası parçanın `extruder`'ı, yoksa nesneninki, o da yoksa (ya da 0 ise) 1'dir; renkler `project_settings.config`
  `filament_colour`'dan. Yüzey boyaması (`paint_color`) okunmaz; boyalı parça tek renk görünür.
- Ölçüm için `ModelScene.Part.isModelVolume`, 3MF destek türlerini ve Studio'nun `normal_part` dışındaki yardımcı hacim
  türlerini ayırır. Tür bilgisi olmayan eski parçalar model hacmi sayılır. Bu işaret çizilen geometriyi değiştirmez.
- Studio arayüzünden dışa aktarılan ve yazıcıdan indirilen dilimlenmiş dosyanın `<resources>`'ı boştur, sahne tablasızdır; ajanın
  hazırladığı `.gcode.3mf` ağları taşır.
- `ModelSceneTests` yerleşimi, dönüşüm sırasını, yuva/renk seçimini, düz 3MF'i ve ağsız dosyayı sabitler.

Değişiklik tetikleyicisi: `ThreeMF.modelScene`, `ModelScene` ya da `ModelXML` değişince bu bölüm ve uygulamanın belgesi aynı PR'da güncellenir.
