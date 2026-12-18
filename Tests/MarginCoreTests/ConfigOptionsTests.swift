import Foundation
import Testing
@testable import MarginCore

@Suite struct DisabledAppTests {
    let game = AppContext(bundleID: "com.example.game", name: "Game")

    @Test func aDisabledAppHasNoEdgesOrCorners() {
        var config = MarginConfig.standard
        config.setDisabled(true, in: "com.example.game")
        #expect(config.resolve(game).isEmpty)
        #expect(config.guide(for: game).isEmpty)
        #expect(!config.resolve(AppContext(bundleID: "com.apple.Safari")).isEmpty)
    }

    @Test func itsOwnSetupAndTheCapsLayerStayOffToo() {
        var config = MarginConfig.standard
        config.capsLayer = true
        config.apps = [Profile(name: "Game", bundleIDs: ["com.example.game"], bindings: [.rightEdge: .slider(.volume)])]
        config.setDisabled(true, in: "com.example.game")
        #expect(config.resolve(game, capsHeld: true).isEmpty)
    }

    @Test func turningItBackOnRestoresEverythingAndNeverListsTwice() {
        var config = MarginConfig.standard
        let before = config.resolve(game)
        config.setDisabled(true, in: "com.example.game")
        config.setDisabled(true, in: "com.example.game")
        #expect(config.disabledApps == ["com.example.game"])
        config.setDisabled(false, in: "com.example.game")
        #expect(config.disabledApps.isEmpty)
        #expect(config.resolve(game) == before)
    }

    @Test func anAppThatCantBeNamedIsNeverDisabled() {
        var config = MarginConfig.standard
        config.setDisabled(true, in: "com.example.game")
        #expect(!config.isDisabled(in: nil))
    }
}

@Suite struct NewOptionTests {
    @Test func aConfigFromBeforeTheseOptionsLoadsWithThemOff() throws {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(MarginConfig.standard)) as? [String: Any])
        for key in ["magicMouse", "disabledApps", "volumeNotch"] { object[key] = nil }
        let config = try JSONDecoder().decode(MarginConfig.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(!config.magicMouse && config.disabledApps.isEmpty && config.volumeNotch == nil)
    }

    @Test func theyRoundTripAndAHandEditedNotchIsKeptInRange() throws {
        var config = MarginConfig.standard
        config.magicMouse = true
        config.disabledApps = ["com.example.game"]
        config.volumeNotch = 0.4
        #expect(try JSONDecoder().decode(MarginConfig.self, from: JSONEncoder().encode(config)) == config)

        config.volumeNotch = 7
        #expect(try JSONDecoder().decode(MarginConfig.self, from: JSONEncoder().encode(config)).volumeNotch == 1)
    }
}

@Suite struct VolumeLandmarkTests {
    @Test func reachingSilenceTicksOnce() {
        #expect(Detents.volumeLandmark(from: 0.05, to: 0, notch: nil))
        // Still pulling down at the bottom, and leaving it, are ordinary travel.
        #expect(!Detents.volumeLandmark(from: 0, to: 0, notch: nil))
        #expect(!Detents.volumeLandmark(from: 0, to: 0.05, notch: nil))
    }

    @Test func theNotchTicksFromEitherSideAndWhenLandedOn() {
        #expect(Detents.volumeLandmark(from: 0.3, to: 0.45, notch: 0.4))
        #expect(Detents.volumeLandmark(from: 0.45, to: 0.3, notch: 0.4))
        #expect(Detents.volumeLandmark(from: 0.3, to: 0.4, notch: 0.4))
        // Moving off it doesn't tick again.
        #expect(!Detents.volumeLandmark(from: 0.4, to: 0.45, notch: 0.4))
    }

    @Test func travelElsewhereIsOrdinary() {
        #expect(!Detents.volumeLandmark(from: 0.5, to: 0.6, notch: 0.4))
        #expect(!Detents.volumeLandmark(from: 0.5, to: 0.6, notch: nil))
    }
}
