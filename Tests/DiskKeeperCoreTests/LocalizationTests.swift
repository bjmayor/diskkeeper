import Testing
@testable import DiskKeeperCore

@Suite struct LocalizationTests {
    @Test func keysReplaceInterpolationsWithPlaceholders() {
        let count = 5
        let text = LText("再显示 \(count) 项", "Show \(count) More")
        #expect(text.pieces[0].en.key == "Show %@ More")
        #expect(LText("100%", "100% done").pieces[0].en.key == "100%% done")
        #expect(text.en == "Show 5 More")
        #expect(text.zh == "再显示 5 项")
    }

    @Test func fillSupportsPositionalArguments() {
        #expect(LTemplate.fill("%@ von %@", ["3", "10"]) == "3 von 10")
        #expect(LTemplate.fill("%2$@ の %1$@", ["A", "B"]) == "B の A")
        #expect(LTemplate.fill("100%% %@", ["x"]) == "100% x")
    }

    @Test func untranslatedLanguagesFallBackToEnglish() {
        let text = LText("可用", "Available")
        #expect(text.render("xx") == "Available")
        #expect(LText(verbatim: "report.pdf").render("de") == "report.pdf")
    }

    @Test func nestedTextUsesSameLanguage() {
        let months = LText("3 个月", "3 months")
        let text = LText("只保留最近\(months)", "Keep the last \(months)")
        #expect(text.zh == "只保留最近3 个月")
        #expect(text.en == "Keep the last 3 months")
        #expect(text.pieces[0].en.key == "Keep the last %@")
    }

    @Test func joinedAndAppendingKeepPiecesSeparate() {
        let joined = LText.joined([LText("甲", "A"), LText("乙", "B")])
        #expect(joined.en == "A · B")
        #expect(joined.zh == "甲 · 乙")
        #expect(LText("甲", "A").appending(LText(verbatim: "!")).en == "A!")
    }

    @Test(arguments: [
        (["zh-Hans-CN"], "zh-Hans"), (["zh-Hant-TW"], "zh-Hant"), (["zh-HK"], "zh-Hant"),
        (["de-DE"], "de"), (["pt-PT"], "pt-BR"), (["ja-JP"], "ja"), (["ru-RU", "fr-FR"], "fr"),
        (["ru-RU"], "en"), ([], "en"),
    ])
    func resolvesLanguages(preferred: [String], expected: String) {
        #expect(Localization.resolve(preferred) == expected)
    }
}

@Suite struct TranslationTableTests {
    @Test func generatedTablesAreUsed() {
        let text = LText("智能清理", "Smart Clean")
        #expect(text.render("de") != "Smart Clean")
        #expect(text.render("ja") != "Smart Clean")
        #expect(text.render("xx") == "Smart Clean")
    }

    @Test func positionalArgumentsReorder() {
        let threshold = "30 GB"
        let days = 21
        let text = LText("按现在的速度，约 \(days) 天后低于 \(threshold)",
                         "At this pace, below \(threshold) in about \(days) days")
        #expect(text.render("zh-Hant") == "照目前速度，約 21 天後低於 30 GB")
        #expect(text.render("de") == "In diesem Tempo in etwa 21 Tagen unter 30 GB")
    }

    @Test func everySupportedLanguageHasATable() {
        for language in Localization.supported where !["en", "zh-Hans"].contains(language) {
            #expect(Translations.lookup(language: language, key: "Smart Clean") != nil, "\(language)")
        }
    }
}
