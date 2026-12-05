import Combine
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
        XCTAssertFalse(SpeakSelectionIntent.openAppWhenRun)
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertTrue(modes?.contains("audio") == true)
        let intent = SpeakSelectionIntent()
        intent.text = "A selected passage."
        _ = try await intent.perform()
        XCTAssertEqual(PhoneSpeech.shared.text, intent.text)
        XCTAssertTrue(PhoneSpeech.shared.isSpeaking)
        XCTAssertEqual(PhoneSpeech.shared.status, "Speaking")
        PhoneSpeech.shared.stop()
        XCTAssertFalse(PhoneSpeech.shared.isSpeaking)
        PhoneSpeech.shared.speak("   ")
        XCTAssertFalse(PhoneSpeech.shared.isSpeaking)
    }

    func testShortcutSpeechFinishesAfterTheActionReturns() async throws {
        let speech = PhoneSpeech.shared
        let intent = SpeakSelectionIntent()
        intent.text = "Finish reading this sentence aloud."
        defer { speech.stop() }
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "phoneVoice")
        defaults.set(PhoneVoice.system.rawValue, forKey: "phoneVoice")
        defer { defaults.set(previous, forKey: "phoneVoice") }
        let finished = expectation(description: "System speech finished")
        let observation = speech.$status
            .drop(while: { $0 != "Speaking" })
            .first(where: { $0.isEmpty })
            .sink { _ in finished.fulfill() }
        defer { observation.cancel() }
        _ = try await intent.perform()
        await fulfillment(of: [finished], timeout: 15)
        XCTAssertNil(speech.errorMessage)
        XCTAssertFalse(speech.isSpeaking)
    }

    #if targetEnvironment(simulator)
    func testSharedPhononReportsModelErrorWhenUnavailable() async {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: "phoneVoice")
        defaults.set(PhoneVoice.phonon.rawValue, forKey: "phoneVoice")
        defer { defaults.set(previous, forKey: "phoneVoice") }
        let intent = SpeakSelectionIntent()
        intent.text = "Use the selected neural voice."
        do {
            _ = try await intent.perform()
            XCTFail("Expected the simulator model availability error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("physical iPhone"))
            XCTAssertFalse(PhoneSpeech.shared.isSpeaking)
        }
    }
    #endif

    func testConcurrentModelTransfersReportBytesAndStalls() {
        var transfer = ModelTransfer()
        let start = transfer.lastActivity
        transfer.record(task: 1, bytes: 1000, now: start)
        transfer.record(task: 2, bytes: 1300, now: start)
        transfer.record(task: 1, bytes: 1000, now: start + .seconds(5))
        XCTAssertEqual(transfer.received, 2300)
        XCTAssertTrue(transfer.status(at: start + .seconds(12)).contains("No new data for 12s"))
        transfer.record(task: 2, bytes: 2000, now: start + .seconds(13))
        XCTAssertEqual(transfer.received, 3000)
        XCTAssertTrue(transfer.status(at: start + .seconds(13)).contains("Downloading"))
    }

    // Run from the ModelSmoke scheme to exercise the pinned production downloads.
    func testModelAudio() async throws {
        let name = try XCTUnwrap(ProcessInfo.processInfo.environment["SAYIT_PHONE_SMOKE_VOICE"])
        let voice = try XCTUnwrap(PhoneVoice(rawValue: name))
        let neural = NeuralSpeech()
        // Exercise both the reader GPU path and the iOS CPU path used by Share.
        for background in voice == .phonon ? [false, true] : [false] {
            try await neural.prepare(voice, background: background) { _ in }
            let audio = try await neural.synthesize("Hello from Say It.", background: background)
            XCTAssertEqual(audio.rate, 24_000)
            XCTAssertGreaterThan(audio.samples.count, audio.rate / 5)
            XCTAssertTrue(audio.samples.allSatisfy(\.isFinite))
            XCTAssertTrue(audio.samples.contains { abs($0) > 0.002 })
        }
    }
}
