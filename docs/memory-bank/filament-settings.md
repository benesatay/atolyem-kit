# Baskıya giden filament ayarları — kit tarafı

Kurallar, gerekçeleri ve kullanıcı kararı `atolyem` reposunun `docs/memory-bank/filament-settings.md` belgesindedir; burada tekrar edilmez. Bu belge kuralların kit'teki sembollerini ve kabul testlerini eşler.

| Kural | Semboller | Kabul (`SlicedFilamentsTests`) |
|---|---|---|
| FS-01 Profil makaraya aittir | `SlicedFilaments.profileMatches`, `Preparation.validateAssignments`, `FilamentProfileResolver.filamentID` | `testSmartPLASpoolRejectsGenericPLAAndPETGProfiles`, `testFilamentIDMustMatchTheSpoolProfile`, `testPorimaFlexRequiresExactA1ProfileAndID` |
| FS-02 Dilimlenen dosya atanan profili taşır | `Preparation.run` | `testPreparationRejectsAFileSlicedWithAnotherProfile` |
| FS-03 Sıcaklıklar üretici aralığındadır | `FilamentLimits`, `SlicedFilaments.findings`, `FilamentRules.validated` | `testTemperaturesOutsideMakerRangeBlockAndMissingRangeWarns`, `testLimitsAreValidatedAndStoredOnTheSpool`, `testMatchingProfileAndTemperaturesInsideMakerRangePass`, `testNozzleCeilingBlocksEvenWhenTheMakerRangeAllowsIt` (A1 nozul tavanı 300 °C; `atolyem` belgesinde FS-07) |
| FS-04 İçe aktarılan dosyaya uyan makara vardır | `SlicedFilaments.findings(inventory:)`, `matchingSpools` | `testUnassignedFileNeedsASpoolThatPassesEveryUsedSlot` |

Bakım tetikleyicisi: bu sembollerin davranışı değişirse `atolyem` belgesindeki kural ve bu tablo aynı değişiklikte güncellenir.
