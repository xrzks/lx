import Testing

@testable import LxCore

@Suite struct LanguagesTests {
  let supported = ["en-GB", "de-CH", "de", "en", "fr", "zh", "zh-TW", "pt", "pt-PT", "ar-AE", "it"]

  @Test func looksUpCodes() {
    #expect(Languages.lookup("de", in: supported) == "de")
    #expect(Languages.lookup("DE", in: supported) == "de")
    #expect(Languages.lookup("german", in: supported) == nil)
    #expect(Languages.lookup("de-CH", in: supported) == "de-CH")
    #expect(Languages.lookup("pt_pt", in: supported) == "pt-PT")
    #expect(Languages.lookup("ar", in: supported) == "ar-AE")
  }

  @Test func parsesOneOrTwoLanguages() throws {
    let one = try LanguagePair.parse("en", supported: supported)
    #expect(one.pair == LanguagePair(target: "en") && one.text == "")
    let two = try LanguagePair.parse(" de  en ", supported: supported)
    #expect(two.pair == LanguagePair(source: "de", target: "en") && two.text == "")
  }

  @Test func parsesTextAfterLanguages() throws {
    let two = try LanguagePair.parse("en de Krankenhaus", supported: supported)
    #expect(two.pair == LanguagePair(source: "en", target: "de") && two.text == "Krankenhaus")
    let one = try LanguagePair.parse("fr good  morning\n", supported: supported)
    #expect(one.pair == LanguagePair(target: "fr") && one.text == "good  morning")
  }

  @Test func rejectsBadPairs() {
    #expect(throws: LanguageError.missing) { try LanguagePair.parse(" ", supported: supported) }
    #expect(throws: LanguageError.unknown("xx")) {
      try LanguagePair.parse("xx de", supported: supported)
    }
    #expect(throws: LanguageError.same("de")) {
      try LanguagePair.parse("de de-CH", supported: supported)
    }
  }

  @Test func keepsScriptsApart() {
    #expect(Languages.same("de", "de-CH"))
    #expect(!Languages.same("zh", "zh-TW"))
    #expect(!Languages.same("de", "en"))
  }

  @Test func flipsAPairWhenTheTextIsInItsTarget() {
    let pair = LanguagePair(source: "de", target: "en")
    #expect(pair.direction(detected: "de") == .translate(from: "de", to: "en"))
    #expect(pair.direction(detected: "en") == .translate(from: "en", to: "de"))
    #expect(pair.direction(detected: nil) == .translate(from: "de", to: "en"))
  }

  @Test func needsAnotherLanguageForALoneTarget() {
    let pair = LanguagePair(target: "en")
    #expect(pair.direction(detected: "fr") == .translate(from: "fr", to: "en"))
    #expect(pair.direction(detected: "en-GB") == .already("en"))
    #expect(pair.direction(detected: nil) == .unknown)
  }

  @Test func detectsTheLanguage() {
    #expect(Languages.detect("Wo ist der Bahnhof, bitte?", among: supported) == "de")
    #expect(
      LanguagePair(source: "de", target: "en").direction(
        for: "Where is the station, please?", supported: supported)
        == .translate(from: "en", to: "de"))
  }
}
