import Foundation
import Testing
@testable import MarginCore

@Suite struct EdgeSuggesterTests {
    private let menus: [(path: [String], combo: String?)] = [
        (["Apple", "Force Quit…"], "opt+cmd+escape"),
        (["Preview", "Hide Preview"], "cmd+h"),
        (["File", "Close Window"], "cmd+w"),
        (["Edit", "Copy"], "cmd+c"),
        (["View", "Zoom In"], "cmd+="),
        (["View", "Thumbnails"], "opt+cmd+2"),
        (["Go", "Next Item"], "opt+down"),
        (["Go", "Previous Item"], "opt+up"),
        (["Go", "Go to Page…"], "opt+cmd+g"),
        (["Go", "Back"], "cmd+["),
        (["Go", "Forward"], "cmd+]"),
        (["Tools", "Rotate Left"], "cmd+l"),
        (["Tools", "Rotate Right"], "cmd+r"),
        (["Tools", "Annotate"], nil),
        (["Tools", "Annotate", "Next Item"], "ctrl+cmd+n"),
        (["Window", "Recent Things", "Report.pdf"], "cmd+1"),
        (["Window", "Move & Resize", "Left"], "ctrl+left"),
        (["Window", "Move & Resize", "Right"], "ctrl+right"),
        (["Help", "Preview Help"], "cmd+shift+/"),
    ]

    private var candidates: [EdgeSuggester.Candidate] { EdgeSuggester.candidates(menus, appName: "Preview") }
    private var pairs: [EdgeSuggester.Pair] { EdgeSuggester.pairs(candidates) }
    private var singles: [EdgeSuggester.Candidate] { EdgeSuggester.singles(candidates, besides: pairs) }

    @Test func offersOnlySafeCommandsWithShortcuts() {
        #expect(candidates.map(\.label) == [
            "Thumbnails", "Go > Next Item", "Previous Item", "Go To Page", "Back", "Forward", "Rotate Left", "Rotate Right", "Annotate > Next Item",
        ])
    }

    @Test func theAppMenuIsSkippedWhateverItsCalled() {
        let chrome: [(path: [String], combo: String?)] = [(["Chrome", "Hide Google Chrome"], "cmd+h"), (["View", "Reload"], "cmd+r")]
        #expect(EdgeSuggester.candidates(chrome, appName: "Google Chrome").map(\.label) == ["Reload"])
    }

    @Test func theLimitKeepsTheFirstCommands() {
        #expect(EdgeSuggester.candidates(menus, appName: "Preview", limit: 2).count == 2)
    }

    @Test func oppositesInOneMenuPairWithForwardRightOrUp() {
        #expect(pairs.map(\.label) == ["Item", "Back / Forward", "Rotate Left / Rotate Right"])
        #expect(pairs[0].forward.combo == "opt+down")
        #expect(pairs[1].forward.combo == "cmd+]")
        #expect(pairs[2].forward.combo == "cmd+r")
        #expect(singles.map(\.label) == ["Thumbnails", "Go To Page", "Annotate > Next Item"])
    }

    @Test func unrelatedCommandsNeverPair() {
        let tabs: [(path: [String], combo: String?)] = [(["File", "New Tab"], "cmd+t"), (["File", "Reopen Tab"], "shift+cmd+t"), (["File", "New Window"], "cmd+n")]
        #expect(EdgeSuggester.pairs(EdgeSuggester.candidates(tabs, appName: "App")).isEmpty)
    }

    @Test func thePromptListsPairsAndCornerCommandsByMenu() {
        let prompt = EdgeSuggester.prompt(appName: "Preview", pairs: pairs, singles: singles)
        #expect(prompt.contains("- Go: Back / Forward"))
        #expect(prompt.contains("- Tools > Annotate: Annotate > Next Item"))
        #expect(!prompt.contains("Rotate Left\n"))
    }

    @Test func anEdgeTakesAPairAndACornerOneCommand() {
        let bindings = EdgeSuggester.bindings([
            .init(zone: .topEdge, choice: "Item"), .init(zone: .topLeft, choice: "Thumbnails"),
        ], pairs: pairs, singles: singles)
        #expect(bindings[.topEdge] == Packs.named("Item", Packs.step("opt+down", "opt+up")))
        #expect(bindings[.topLeft]?.tap == Action(.keyCombo, "opt+cmd+2"))
        #expect(bindings[.topLeft]?.name == "Thumbnails")
    }

    @Test func picksThatDontHoldUpAreDropped() {
        let bindings = EdgeSuggester.bindings([
            .init(zone: .topEdge, choice: "Thumbnails"), .init(zone: .leftEdge, choice: "Made Up"),
            .init(zone: .bottomEdge, choice: EdgeSuggester.none), .init(zone: .topLeft, choice: "Item"),
        ], pairs: pairs, singles: singles)
        #expect(bindings.isEmpty)
    }

    @Test func aChoiceIsUsedOnce() {
        let bindings = EdgeSuggester.bindings([
            .init(zone: .topEdge, choice: "Item"), .init(zone: .leftEdge, choice: "Item"),
        ], pairs: pairs, singles: singles)
        #expect(Array(bindings.keys) == [.topEdge])
    }

    @Test func anEdgeIsNamedForWhatItsPairShares() {
        #expect(EdgeSuggester.name("Show Next Tab", "Show Previous Tab") == "Tab")
        #expect(EdgeSuggester.name("Bigger", "Smaller") == "Smaller / Bigger")
        #expect(EdgeSuggester.name("Forward…", "Back") == "Back / Forward")
    }
}
