import BudsCore
import XCTest

final class LocalizationTests: XCTestCase {
    override func tearDown() {
        LocalizationStore.shared.overrideLanguage = nil
        super.tearDown()
    }

    func testAllTranslationsAreNonEmpty() {
        XCTAssertFalse(L10n.translations.isEmpty)
        for (zh, entry) in L10n.translations {
            XCTAssertFalse(zh.isEmpty)
            XCTAssertFalse(entry.en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty EN for: \(zh)")
            XCTAssertFalse(entry.ru.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty RU for: \(zh)")
        }
        for (zh, entry) in L10n.v18Translations {
            XCTAssertFalse(zh.isEmpty)
            XCTAssertFalse(entry.en.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty EN v18 for: \(zh)")
            XCTAssertFalse(entry.ru.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty RU v18 for: \(zh)")
        }
    }

    func testSystemLanguageResolution() {
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["ru-RU", "en-US"]), .ru)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["en-US", "ru-RU"]), .en)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["zh-Hans-CN", "en-US"]), .zhHans)
        XCTAssertEqual(AppLanguage.system.resolved(preferredLanguages: ["fr-FR"]), .en)
    }

    func testProtocolLabelsLocalize() {
        LocalizationStore.shared.overrideLanguage = .en
        XCTAssertEqual(NoiseMode.noiseCancellation.label, "ANC")
        XCTAssertEqual(NoiseMode.transparency.label, "Transparency")
        XCTAssertEqual(NoiseMode.off.label, "Off")
        XCTAssertEqual(ANCLevel.max.label, "Deep")
        XCTAssertEqual(EQPreset.bass.label, "Bass")

        LocalizationStore.shared.overrideLanguage = .ru
        XCTAssertEqual(NoiseMode.noiseCancellation.label, "Шумоподавление")
        XCTAssertEqual(NoiseMode.transparency.label, "Прозрачность")
        XCTAssertEqual(NoiseMode.off.label, "Выкл")
        XCTAssertEqual(ANCLevel.max.label, "Глубокое")
        XCTAssertEqual(EQPreset.bass.label, "Басы")

        LocalizationStore.shared.overrideLanguage = .zhHans
        XCTAssertEqual(NoiseMode.noiseCancellation.label, "降噪")
        XCTAssertEqual(NoiseMode.transparency.label, "通透")
        XCTAssertEqual(NoiseMode.off.label, "关闭")
        XCTAssertEqual(ANCLevel.max.label, "深度")
        XCTAssertEqual(EQPreset.bass.label, "澎湃低音")
    }
}
