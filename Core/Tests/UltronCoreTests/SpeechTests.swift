import XCTest
@testable import UltronCore

final class SpeechTextTests: XCTestCase {
    func testCleanForSpeech() {
        XCTAssertEqual(SpeechText.clean("**Check** code P0300 first."), "Check code P zero three zero zero first.")
        XCTAssertEqual(SpeechText.clean("Torque to 90 ft-lbs."), "Torque to 90 foot pounds.")
        XCTAssertEqual(SpeechText.clean("Use a 10mm socket at 35 psi"), "Use a 10 millimeter socket at 35 P S I")
        XCTAssertEqual(SpeechText.clean("1. First step\n2. Second step"), "First step Second step")
        XCTAssertEqual(SpeechText.clean("Idle at 750 rpm — steady."), "Idle at 750 R P M , steady.")
        XCTAssertEqual(SpeechText.clean("Coolant at 195°F is fine 👍"), "Coolant at 195 degrees Fahrenheit is fine")
    }

    func testSentenceSplit() {
        var (ready, rest) = SpeechText.split("No. That is a terrible idea and you know it. Tow the car to the sh")
        XCTAssertEqual(ready, ["No. That is a terrible idea and you know it."])
        XCTAssertEqual(rest, "Tow the car to the sh")
        (ready, rest) = SpeechText.split("Gap them at 0.040 inches. Then")
        XCTAssertEqual(ready, ["Gap them at 0.040 inches."])
    }

    func testSentenceStreamSpeaksEachSentenceOnce() {
        let reply = "Somewhere an engineer was paid to put it there. Go in from below with a long extension. It is the design."
        var stream = SentenceStream()
        var spoken: [String] = []
        // The model's reply arrives a few characters at a time, always as the whole text so far.
        var soFar = ""
        for character in reply {
            soFar.append(character)
            spoken += stream.update(soFar)
        }
        spoken += stream.finish()
        XCTAssertEqual(spoken, ["Somewhere an engineer was paid to put it there.",
                                "Go in from below with a long extension.",
                                "It is the design."])
    }

    func testToneIsAValidWavFile() {
        let data = Tone.wav(frequency: 880, seconds: 0.1, sampleRate: 22050)
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        XCTAssertEqual(data.count, 44 + 2205 * 2)
    }
}

final class WakeTests: XCTestCase {
    func testHearsTheWakePhrase() {
        XCTAssertEqual(Wake.find(in: "Hey Ultron")?.remainder, "")
        XCTAssertEqual(Wake.find(in: "Hey, Ultron. What time is it?")?.remainder, "What time is it?")
        XCTAssertEqual(Wake.find(in: "hey ultra on set a timer for ten minutes")?.remainder, "set a timer for ten minutes")
        XCTAssertEqual(Wake.find(in: "Hey all tron, log job brake flush")?.remainder, "log job brake flush")
        XCTAssertEqual(Wake.find(in: "okay Altron status report")?.remainder, "status report")
        // Shop talk before the wake phrase is ignored.
        XCTAssertEqual(Wake.find(in: "hand me the ten millimeter hey Ultron what's the torque on a lug nut")?.remainder,
                       "what's the torque on a lug nut")
        // The last wake phrase wins if he says it twice.
        XCTAssertEqual(Wake.find(in: "Hey Ultron. Hey Ultron, are you there?")?.remainder, "are you there?")
    }

    func testIgnoresOrdinaryTalk() {
        for text in ["", "hey", "hey can you hand me that", "the ultrasound was fine", "I watched Age of Ultron last night",
                     "ultra low sulfur diesel", "hey all, lunch is here"] {
            XCTAssertNil(Wake.find(in: text), text)
        }
        // The name alone only counts when that option is on.
        XCTAssertNotNil(Wake.find(in: "Ultron what time is it", nameAlone: true))
    }

    func testRemainderSurvivesTheRecognizerRevisingItself() {
        // The recognizer first writes "hey ultra", wakes the app, then rewrites the text.
        let hit = Wake.find(in: "hey ultra")!
        XCTAssertEqual(hit.nextWord, 2)
        let revised = "Hey Ultron what's the gap on these plugs"
        XCTAssertEqual(Wake.find(in: revised)?.remainder, "what's the gap on these plugs")
        // If a later revision loses the wake phrase altogether, fall back to the word position.
        XCTAssertNil(Wake.find(in: "Hale tron what's the gap"))
        XCTAssertEqual(Wake.remainder(of: "Hale tron what's the gap", from: hit.nextWord), "what's the gap")
    }
}
