# A1 protokolü — ölçümler

Bambu Lab A1 (Developer Mode ve LAN-only açık, AMS yok) üzerinde ölçülen değerler. Koddaki karşılıkları
`Sources/AtolyemKit/Printer/PrinterProtocolValues.swift` ve `PrinterTrust.swift`'tedir. Protokolün genel tarifi
[OpenBambuAPI](https://github.com/Doridian/OpenBambuAPI) belgelerindedir; Bambu resmi bir LAN API'si yayımlamaz ve
bir firmware güncellemesi bu değerleri değiştirebilir.

## Işık komutunun kaynağı

[OpenBambuAPI](https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md#systemledctrl) ve
[ha-bambulab](https://github.com/greghesp/ha-bambulab/blob/main/custom_components/bambu_lab/pybambu/commands.py)
(MIT) temel alınmıştır. `system.ledctrl` yalnız `chamber_light` için `on` veya `off` gönderir.
Başarılı yankı tek başına yeterli değildir. Yeni `print.lights_report` içinde aynı ışığın hedef modu aranır.

## Cihaz ölçümleri

| Konu | Ölçüm |
|---|---|
| Sertifika | 8883, 990 ve 6000 aynı yaprak sertifikayı verir. Yaprak CN = seri numarası, issuer `C=CN, O=BBL Technologies Co., Ltd, CN=BBL CA`. Cihaz zincirde öz-imzalı BBL CA'yı da gönderir; bu kök Bambu Studio 02.08'in `Resources/cert/printer.cer` dosyasındaki BBL CA ile bayt bayt aynıdır (SHA-256 `030bca81…e4d840`) ve yaprak ona karşı doğrulanır. BBL CA 1 Nisan 2032'de, yaprak 2036'da sona erer. |
| MQTT | `8883`, TLS, kullanıcı `bblp`, parola LAN erişim kodu. CONNECT rc 0; `pushall` ile tam rapor (`gcode_state`, `print_error`, `sdcard`, `print_type`). Rapor `device/<seri>/report`, istek `device/<seri>/request`. |
| QoS | A1 komutu QoS 1'de uygular ama PUBACK göndermez. Komut QoS 0 gider; onay aynı `sequence_id`'li yankıdan (`result`) ya da beklenen durumdan okunur. |
| FTPS | `990` implicit TLS, `bblp`. Liste, `STOR`, `RETR` ve `DELE` kök dizinde (`/` = SD kart kökü) çalışır. Veri kanalı TLS oturum yeniden kullanımı istemez. |
| `project_file` | `param` `Metadata/plate_1.gcode`, `url` `file:///sdcard/<ad>`, `bed_type` `auto`, `use_ams` false, `ams_mapping` `[]` → `result: success`. Durum IDLE → ~4 sn PREPARE → ~13 sn RUNNING. |
| Plaka | Tek plakalı dışa aktarımda dosya adı `plate_2` dese de gcode `plate_1`'dir. Plaka 3MF içindeki `Metadata/plate_N.gcode` girdilerinden okunur (`ThreeMF.plates`). |
| `stop` | ~4 sn içinde `gcode_state` FAILED, `print_error` 50348044 (0x0300400C, kullanıcı iptali), `print_type` idle. Kod sonraki raporlarda kalır; `PrinterReport.hasActiveError` bunu engel saymaz. |
| `pause`/`resume` | Uygulamadan denendi: PAUSE → RUNNING. |
| Harici makara | AMS yokken `ams.ams` boş, `tray_now` `254`. `vt_tray` yazıcıda ya da Studio'da harici makara için seçilen filamenti taşır, makarayı algılamaz: Generic PLA Silk seçiliyken `tray_type` `PLA`, `tray_info_idx` `GFL96` (Studio'daki `Generic PLA Silk @base.json`'ın `filament_id`'si), gümüş makarada `tray_color` `000000FF`, `tray_sub_brands` boş, `remain` 0. |
| Basılan dosya | Bitiş raporunda `gcode_file` boş gelir; baskı sürerken `gcode_file` ve `subtask_name` tutulur. Studio'dan gönderilen baskının dosyası SD kart kökündedir (`/<görev>.gcode.3mf`); `/cache/` yerel baskılar için yedek adaydır. |
| MakerWorld kimliği | 3MF'teki `DesignModelId`/`DesignProfileId` MakerWorld adresindeki numaralarla aynı değildir; adres dosyadan üretilemez. |
| Kamera | `6000` TLS, aynı pin. 80 baytlık giriş: küçük-endian `0x40`, `0x3000`, `0`, `0`, ardından 32'şer bayta sıfırla doldurulmuş `bblp` ve erişim kodu. Her kare 16 baytlık başlık (ilk 4 bayt küçük-endian boyut) ve JPEG (`FF D8` … `FF D9`). Biçim [OpenBambuAPI video.md](https://github.com/Doridian/OpenBambuAPI/blob/main/video.md) ve ha-bambulab `ChamberImageThread`'den; yazıcı izleyici sayısını sınırlar. 6000'in yaprağı 8883 ile aynı. A1'de kare 1536×1080, yaklaşık 2,3 saniyede bir, 120–140 KB (2026-12-21, boşta, 20 sn ölçüldü). |
