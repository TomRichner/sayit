import SwiftUI
import UIKit
import XCTest
@testable import SayIt_iOS

@MainActor
final class PhoneSelectionTests: XCTestCase {
    func testSelectionMenuReadsOnlyHighlightedWords() throws {
        let fullText = "Before 🌿 highlighted words. After."
        var spoken: String?
        let coordinator = SelectionEditor(text: .constant(fullText)) { spoken = $0 }.makeCoordinator()
        let view = UITextView()
        view.text = fullText
        let range = (fullText as NSString).range(of: "🌿 highlighted words")
        let menu = try XCTUnwrap(coordinator.textView(view, editMenuForTextIn: range, suggestedActions: []))
        let action = try XCTUnwrap(menu.children.first as? UIAction)
        XCTAssertEqual(action.title, "Say It")
        UIButton(primaryAction: action).sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(spoken, "🌿 highlighted words")
        XCTAssertNil(coordinator.textView(view, editMenuForTextIn: NSRange(location: 0, length: 0), suggestedActions: []))
    }

    func testSharedSelectionReachesReaderAndCanBeStopped() async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "phoneVoice")
        defer {
            defaults.set(previous, forKey: "phoneVoice")
            PhoneSpeech.shared.stop()
        }
        defaults.set(PhoneVoice.system.rawValue, forKey: "phoneVoice")
        let intent = SpeakSelectionIntent()
        intent.text = "A selected passage."
        _ = try await intent.perform()
        XCTAssertEqual(PhoneSpeech.shared.text, intent.text)
        XCTAssertTrue(PhoneSpeech.shared.isSpeaking)
        PhoneSpeech.shared.stop()
        XCTAssertFalse(PhoneSpeech.shared.isSpeaking)
        PhoneSpeech.shared.speak("   ")
        XCTAssertFalse(PhoneSpeech.shared.isSpeaking)
    }

    // Run from the ModelSmoke scheme to exercise the pinned production downloads.
    func testModelAudio() async throws {
        let name = try XCTUnwrap(ProcessInfo.processInfo.environment["SAYIT_PHONE_SMOKE_VOICE"])
        let voice = try XCTUnwrap(PhoneVoice(rawValue: name))
        let neural = NeuralSpeech()
        try await neural.prepare(voice) { _ in }
        let audio = try await neural.synthesize("Hello from Say It.")
        XCTAssertEqual(audio.rate, 24_000)
        XCTAssertGreaterThan(audio.samples.count, audio.rate / 5)
        XCTAssertTrue(audio.samples.allSatisfy(\.isFinite))
        XCTAssertTrue(audio.samples.contains { abs($0) > 0.002 })
    }
}
