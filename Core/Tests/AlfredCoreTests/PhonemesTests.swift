import XCTest
@testable import AlfredCore

/// Los resultados esperados son los de eSpeak NG, con el que se entrenó la voz.
final class PhonemesTests: XCTestCase {
    func testSentences() {
        for (text, expected) in [
            ("Buenos días, soy Alfred.", "bwˈenos ðˈias, sˈoɪ alfɾˈed."),
            ("Hace dieciocho grados y no parece que vaya a llover.",
             "ˈaθe ðjeθjˈotʃo ɣɾˈaðos i nˈo paɾˈeθe ke βˈaʝa a ʎoβˈeɾ."),
            ("¿Quieres que te recuerde algo más?", "kjˈeɾes ke te rekwˈeɾðe ˈalɣo mˈas?"),
            ("un vaso, un gato, el dedo", "ˈum bˈaso, ˈuŋ ɡˈato, el ðˈeðo"),
        ] {
            XCTAssertEqual(Phonemes.spanish(text), expected)
        }
    }

    func testWords() {
        for (word, expected) in [
            ("gente", "xˈɛnte"), ("pingüino", "pˌiŋɡuˈino"), ("guerra", "ɡˈera"), ("país", "paˈis"), ("aire", "ˈaɪɾe"),
            ("hueso", "wˈeso"), ("reyes", "rˈeʝes"), ("construir", "kˌonstɾuˈiɾ"), ("excelente", "ˌeksθelˈɛnte"),
            ("universidad", "ˌuniβˌeɾsiðˈad"), ("rápidamente", "rˈapiðamˈente"), ("influencia", "ˌimfluˈɛnθja"),
        ] {
            XCTAssertEqual(Phonemes.spanish(word), expected)
        }
    }

    func testOddInput() {
        XCTAssertEqual(Phonemes.spanish(""), "")
        XCTAssertEqual(Phonemes.spanish("¿¡!"), "")
        XCTAssertEqual(Phonemes.spanish("PP"), "pˈe pˈe")
        // Lo que no sabe leer se omite sin fallar.
        XCTAssertEqual(Phonemes.spanish("hola 東京 🙂"), "ˈola")
    }

    func testRomanNumerals() {
        XCTAssertEqual(SpokenText.spell("siglo XVI"), "siglo dieciséis")
        XCTAssertEqual(SpokenText.spell("siglo V y Juan Carlos I"), "siglo cinco y Juan Carlos I")
        XCTAssertEqual(SpokenText.spell("Alfonso XII"), "Alfonso doce")
    }

    func testTone() {
        let loud = (0..<22050).map { Float(sin(Double($0) * 0.06)) * ($0 < 11025 ? 0.9 : 0.2) }
        let soft = VoiceTone.soften(loud, sampleRate: 22050)
        XCTAssertEqual(soft.count, loud.count)
        XCTAssertLessThan(soft.map(abs).max()!, 0.2)
        XCTAssertEqual(VoiceTone.soften([0, 0], sampleRate: 22050), [0, 0])
    }
}
