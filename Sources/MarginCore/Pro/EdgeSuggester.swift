import Foundation

/// Turns an app's own menu commands into a suggested set of edges, with a
/// language model doing the choosing. Everything here is the part around the
/// model: what it's offered, what it's asked, and what's kept of its answer.
///
/// The model only ranks. Which commands are opposites is worked out here,
/// because a small model asked to pair them itself put New Tab against Reopen
/// Closed Tab. It picks from lists, so it can't invent a shortcut either.
public enum EdgeSuggester {
    /// One menu command, under a label unique in its list.
    public struct Candidate: Equatable, Sendable {
        public var label: String
        public var combo: String
        public var path: [String]
    }

    /// Two commands that undo each other, which is what an edge needs.
    public struct Pair: Equatable, Sendable {
        public var label: String
        public var forward: Candidate
        public var backward: Candidate
    }

    /// What the model chose for one zone: a pair's label on an edge, a
    /// command's on a corner.
    public struct Pick: Equatable, Sendable {
        public var zone: ZoneID
        public var choice: String

        public init(zone: ZoneID, choice: String) {
            self.zone = zone
            self.choice = choice
        }
    }

    /// The label the model picks to leave a zone alone.
    public static let none = "none"

    /// The edges and corners a suggestion may fill. The right edge stays scroll.
    public static let edges: [ZoneID] = [.topEdge, .leftEdge, .bottomEdge]
    public static let corners: [ZoneID] = [.topLeft, .topRight]

    /// Commands every app has, which the universal edges or the keyboard already cover.
    private static let everywhere: Set<String> = [
        "undo", "redo", "cut", "copy", "paste", "select all", "minimize", "minimise", "hide others", "show all",
        "print", "save", "new", "open", "find", "zoom in", "zoom out", "actual size",
    ]

    /// Submenus macOS adds to every app's Window menu, for tiling its windows.
    private static let systemMenus: Set<String> = ["Move & Resize", "Full Screen Tile"]

    /// Words that turn a title into its opposite, the forward one first.
    /// Forward is right or up, as on an edge.
    private static let opposites: [(forward: String, backward: String)] = [
        ("next", "previous"), ("forward", "back"), ("forward", "backward"), ("in", "out"), ("up", "down"),
        ("right", "left"), ("bigger", "smaller"), ("larger", "smaller"), ("increase", "decrease"),
        ("faster", "slower"), ("later", "earlier"), ("newer", "older"), ("more", "less"), ("after", "before"),
    ]

    /// The commands worth offering: ones the app gave a shortcut, outside its
    /// app menu, that are safe to touch by accident. Menu order is kept, since
    /// apps put what matters first.
    public static func candidates(_ commands: [(path: [String], combo: String?)], appName: String, limit: Int = 80) -> [Candidate] {
        let allowed = Dictionary(FeatureCatalog.menuFeatures(commands.map(\.path)).map { ($0.keywords, $0) }, uniquingKeysWith: { first, _ in first })
        // The app menu is the first after Apple's, and isn't always the app's name.
        let appMenu = commands.first { $0.path.first != "Apple" }?.path.first
        var found: [Candidate] = []
        var combos: Set<String> = []
        for command in commands {
            guard let combo = command.combo, let parsed = KeyCombo(combo), !parsed.typesText,
                  let key = KeyCombo.canonical(combo), !combos.contains(key),
                  let feature = allowed[command.path.joined(separator: " > ")], !feature.isRisky,
                  command.path[0] != appName, command.path[0] != appMenu, !command.path.contains(where: systemMenus.contains),
                  !everywhere.contains(MenuMatcher.normalize(feature.title)) else { continue }
            combos.insert(key)
            found.append(Candidate(label: MenuMatcher.normalize(feature.title).capitalized, combo: combo, path: command.path))
        }
        // Two commands can share a title in different menus. Name those by menu too.
        let repeated = Dictionary(grouping: found, by: \.label).filter { $0.value.count > 1 }.keys
        for index in found.indices where repeated.contains(found[index].label) {
            found[index].label = "\(found[index].path[found[index].path.count - 2]) > \(found[index].label)"
        }
        var seen: Set<String> = [none]
        return Array(found.filter { seen.insert($0.label).inserted }.prefix(limit))
    }

    /// The candidates that come in opposite pairs: titles in the same menu that
    /// differ by one word, and that word is an opposite. Each command pairs once.
    public static func pairs(_ candidates: [Candidate]) -> [Pair] {
        func words(_ candidate: Candidate) -> [String] {
            MenuMatcher.normalize(candidate.path.last ?? "").split(separator: " ").map(String.init)
        }
        var taken: Set<String> = []
        var found: [Pair] = []
        for first in candidates where !taken.contains(first.label) {
            let a = words(first)
            for second in candidates where second.label != first.label && !taken.contains(second.label) && second.path.dropLast() == first.path.dropLast() {
                let b = words(second)
                guard a.count == b.count else { continue }
                let differing = zip(a, b).filter { $0 != $1 }
                guard differing.count == 1, let (mine, theirs) = differing.first else { continue }
                let forward: Candidate, backward: Candidate
                if opposites.contains(where: { $0.forward == mine && $0.backward == theirs }) {
                    (forward, backward) = (first, second)
                } else if opposites.contains(where: { $0.forward == theirs && $0.backward == mine }) {
                    (forward, backward) = (second, first)
                } else {
                    continue
                }
                taken.formUnion([first.label, second.label])
                found.append(Pair(label: name(forward.path.last ?? "", backward.path.last ?? ""), forward: forward, backward: backward))
                break
            }
        }
        var seen: Set<String> = [none]
        return found.filter { seen.insert($0.label).inserted }
    }

    /// The candidates left for corners: ones that aren't half of a pair.
    public static func singles(_ candidates: [Candidate], besides pairs: [Pair]) -> [Candidate] {
        let paired = Set(pairs.flatMap { [$0.forward.label, $0.backward.label] })
        return candidates.filter { !paired.contains($0.label) }
    }

    public static let instructions = """
        You set up trackpad edge controls for a Mac app. Sliding a finger along an edge of the trackpad \
        steps one way or the other through something, many times in a row. Tapping a corner runs one \
        command. You are given the app's own menu commands and choose which go where.
        """

    public static func prompt(appName: String, pairs: [Pair], singles: [Candidate]) -> String {
        """
        App: \(appName)

        Pairs for edges, by menu:
        \(pairs.map { "- \($0.forward.path.dropLast().joined(separator: " > ")): \($0.label)" }.joined(separator: "\n"))

        Commands for corners, by menu:
        \(singles.map { "- \($0.path.dropLast().joined(separator: " > ")): \($0.label)" }.joined(separator: "\n"))

        Choose a pair for each of the three edges. Put the pair people use most in this app on the top \
        edge, the next on the left edge, the next on the bottom edge. Prefer moving between things over \
        rearranging them. Choose "\(none)" when no pair is left worth an edge.
        Choose a command for each of the two corners: one people use often in this app that does no \
        harm if run by accident. Choose "\(none)" if nothing fits.
        Use each choice once.
        """
    }

    /// The bindings a set of picks stands for, keeping only what holds up: the
    /// choice must be in its list, and is used once. A bad pick drops its zone
    /// and leaves the others.
    public static func bindings(_ picks: [Pick], pairs: [Pair], singles: [Candidate]) -> [ZoneID: ZoneBinding] {
        var used: Set<String> = []
        var result: [ZoneID: ZoneBinding] = [:]
        for pick in picks where result[pick.zone] == nil && !used.contains(pick.choice) {
            var binding: ZoneBinding
            if pick.zone.isCorner {
                guard let command = singles.first(where: { $0.label == pick.choice }) else { continue }
                binding = .buttons(tap: Action(.keyCombo, command.combo))
            } else {
                guard let pair = pairs.first(where: { $0.label == pick.choice }) else { continue }
                binding = .stepper(forward: Action(.keyCombo, pair.forward.combo), backward: Action(.keyCombo, pair.backward.combo), step: 0.14)
            }
            binding.name = pick.choice
            used.insert(pick.choice)
            result[pick.zone] = binding
        }
        return result
    }

    /// What a pair steps through, from the words its two titles end with:
    /// "Next Tab" and "Previous Tab" make "Tab". Titles that end differently keep both.
    static func name(_ forward: String, _ backward: String) -> String {
        let a = MenuMatcher.normalize(forward).capitalized.split(separator: " "), b = MenuMatcher.normalize(backward).capitalized.split(separator: " ")
        let shared = zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.map(\.0).reversed()
        return shared.isEmpty || shared.count == a.count ? "\(b.joined(separator: " ")) / \(a.joined(separator: " "))" : shared.joined(separator: " ")
    }
}
