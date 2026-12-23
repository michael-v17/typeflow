import AVFoundation
import XCTest
@testable import TypeFlow

/// ⌥⌘R and every ▶: how text is split into spoken phrases, and that the voice
/// the app picks really produces speech. The audio is rendered into buffers,
/// never played.
final class SpeakerTests: XCTestCase {
    private func phrases(_ text: String) -> [String] { Speaker.phrases(text).map(\.0) }

    func testSentencesBecomePhrasesWithALongerPauseAtTheEnd() {
        let p = Speaker.phrases("First sentence. Second one.")
        XCTAssertEqual(p.map(\.0), ["First sentence.", "Second one."])
        XCTAssertEqual(p.map(\.1), [0.3, 0.6])
    }

    func testMarkdownMarksAreNotRead() {
        XCTAssertEqual(phrases("## Results\n- **Tests** pass.\n- Build is `green` now."),
                       ["Results", "Tests pass.", "Build is green now."])
    }

    func testAHardWrappedSentenceIsReadAsOne() {
        XCTAssertEqual(phrases("This sentence was hard\nwrapped across two lines."),
                       ["This sentence was hard wrapped across two lines."])
    }

    func testRulesAndTableBordersAreSkipped() {
        XCTAssertEqual(phrases("━━━━━━\n|---|---|\n"), [])
    }

    /// Whether `voice` produces audio for `text`, rendered into buffers. Waits for the
    /// first audio, not the end: macOS 27 no longer sends the empty last buffer.
    private func producesAudio(_ text: String, _ voice: AVSpeechSynthesisVoice) -> Bool {
        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let audio = expectation(description: "audio")
        audio.assertForOverFulfill = false
        synth.write(utterance) { buffer in
            if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 { audio.fulfill() }
        }
        defer { synth.stopSpeaking(at: .immediate) }
        return XCTWaiter().wait(for: [audio], timeout: 20) == .completed
    }

    func testTheEnglishVoiceSpeaks() throws {
        let voice = try XCTUnwrap(Speaker.bestVoice(for: .english))
        XCTAssertTrue(voice.language.hasPrefix("en"), voice.language)
        XCTAssertTrue(producesAudio("The build is green.", voice))
    }

    func testTheSpanishVoiceSpeaks() throws {
        guard let voice = Speaker.bestVoice(for: .spanish), voice.language.hasPrefix("es") else {
            throw XCTSkip("no Spanish voice installed on this Mac")
        }
        XCTAssertTrue(producesAudio("La compilación está en verde.", voice))
    }
}
