import AppKit
import XCTest
@testable import TypeFlow

/// The first ⌘K on a Spanish draft only translates it; anything with real English
/// in it still gets the full check.
@MainActor
final class QuickTranslateTests: XCTestCase {
    func testSpanishDraftsAreOnlyTranslated() {
        for draft in ["Puedes revisar el pull request y hacer merge?", "ya funciona, gracias",
                      "corre los tests otra vez y dime si falla el build",
                      "La opción por defecto usa Haiku por API. Creo que es más barato usar Luna."] {
            XCTAssertTrue(EnglishCoach.translatesOnly(draft, deep: false, isReply: false), draft)
        }
    }

    func testEnglishWithSomeSpanishStillGetsTheFullCheck() {
        for draft in ["Can you check the función mañana?", "Please rename the button to Añadir and commit",
                      "Fix the login screen. The error says 'Contraseña incorrecta, inténtalo de nuevo'.",
                      "The app shows ¿Estás seguro? before deleting, please remove it",
                      "I think the best opcion is to use the first one porque is faster",
                      "Bien, now run the tests and merge the PR", "When I use typeflow, is only consumes tokens", ""] {
            XCTAssertFalse(EnglishCoach.translatesOnly(draft, deep: false, isReply: false), draft)
        }
    }

    func testTheDeeperCheckAndRepliesStillExplain() {
        let draft = "Puedes revisar el pull request y hacer merge?"
        XCTAssertFalse(EnglishCoach.translatesOnly(draft, deep: true, isReply: false))
        XCTAssertFalse(EnglishCoach.translatesOnly(draft, deep: false, isReply: true))
    }

    func testReadsTheTranslation() throws {
        let r = try XCTUnwrap(EnglishCoach.translation(from: Data(#"{"native":"Commit and push."}"#.utf8)))
        XCTAssertEqual(r.native, "Commit and push.")
        XCTAssertTrue(r.isBareTranslation)
        XCTAssertFalse(r.isClean(for: "haz commit y push"))
        XCTAssertNil(EnglishCoach.translation(from: Data(#"{"native":" "}"#.utf8)))
        XCTAssertNil(EnglishCoach.translation(from: Data("oops".utf8)))
    }

    func testOnlyTerraDropsItsReasoning() {
        let terra = CoachProvider.CodexModel.terra.rawValue, haiku = CoachProvider.ClaudeModel.haiku.rawValue
        XCTAssertEqual(CoachProvider.effort(model: terra), "medium")
        XCTAssertEqual(CoachProvider.effort(model: terra, translating: true), "low")
        XCTAssertEqual(CoachProvider.effort(model: haiku, translating: true), "medium")
    }

    /// With nothing to explain, the right column stays closed.
    func testABareTranslationKeepsTheFullWidth() throws {
        _ = NSApplication.shared
        let window = ComposerWindow { _ in .failed }
        let before = window.sideExplanations
        defer { window.sideExplanations = before }
        window.sideExplanations = true
        window.setFrame(NSRect(x: -10_000, y: -10_000, width: 1500, height: window.frame.height), display: false)
        let r = try XCTUnwrap(EnglishCoach.translation(from: Data(#"{"native":"It works now, thanks."}"#.utf8)))
        window.showCoachResult(r, draft: "ya funciona, gracias")
        XCTAssertNil(window.coachColumns.side)
        XCTAssertEqual(window.coachColumns.main.width, 1460, accuracy: 1)
    }
}
