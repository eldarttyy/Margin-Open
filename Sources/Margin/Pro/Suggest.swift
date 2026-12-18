#if MARGIN_DEV && canImport(FoundationModels)
import AppKit
import FoundationModels
import MarginCore

/// `Margin --suggest <bundle id>...`: asks the on-device Apple Intelligence
/// model to lay out edges for a running app from its own menu commands. A
/// prototype: it prints the suggestion and saves nothing. Reads menus only.
enum Suggest {
    static func run(_ bundleIDs: [String]) {
        setvbuf(stdout, nil, _IOLBF, 0)  // the model is slow, so show each line as it comes
        guard #available(macOS 26.4, *) else { return print("SUGGEST: needs macOS 26.4 or later") }
        let model = SystemLanguageModel.default
        guard case .available = model.availability else { return print("SUGGEST: model unavailable: \(model.availability)") }

        // Menus are read here, on the main thread, before anything is awaited.
        var apps: [(name: String, id: String, commands: [(path: [String], combo: String?)])] = []
        for id in bundleIDs {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else {
                print("APP \(id): not running")
                continue
            }
            let commands = SemanticRunner.menuCommands(pid: app.processIdentifier).map { (path: $0.path, combo: $0.combo) }
            apps.append((app.localizedName ?? id, id, commands))
        }
        Task {
            for app in apps { await suggest(name: app.name, id: app.id, commands: app.commands, model: model) }
            exit(0)
        }
        RunLoop.main.run()
    }

    @available(macOS 26.4, *)
    private static func suggest(name: String, id: String, commands: [(path: [String], combo: String?)], model: SystemLanguageModel) async {
        let candidates = EdgeSuggester.candidates(commands, appName: name)
        let pairs = EdgeSuggester.pairs(candidates)
        var singles = EdgeSuggester.singles(candidates, besides: pairs)
        print("APP \(id) (\(name)): \(commands.count) menu items, \(pairs.count) opposite pairs and \(singles.count) other commands offered")
        for pair in pairs { print("    pair  \(pair.label)  [\(pair.backward.combo) / \(pair.forward.combo)]") }
        guard !candidates.isEmpty else { return print("  no commands with shortcuts to suggest") }
        do {
            // The lists are in the prompt and again in the schema, so a big app
            // can overflow the model. Offer fewer corner commands until it fits.
            var prompt = EdgeSuggester.prompt(appName: name, pairs: pairs, singles: singles)
            var schema = try schema(pairs: pairs, singles: singles)
            let room = model.contextSize - 400
            while singles.count > 10 {
                let size = try await model.tokenCount(for: Prompt(prompt)) + model.tokenCount(for: schema)
                    + model.tokenCount(for: Instructions(EdgeSuggester.instructions))
                if size <= room { break }
                singles.removeLast(max(5, singles.count / 5))
                prompt = EdgeSuggester.prompt(appName: name, pairs: pairs, singles: singles)
                schema = try self.schema(pairs: pairs, singles: singles)
                print("  \(size) tokens is over the \(model.contextSize) the model takes, offering \(singles.count) corner commands")
            }

            let started = Date()
            let session = LanguageModelSession(model: model, instructions: EdgeSuggester.instructions)
            let content = try await session.respond(
                to: prompt, schema: schema, includeSchemaInPrompt: false,
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 400)).content
            print(String(format: "  answered in %.1fs", Date().timeIntervalSince(started)))

            // A zone the model left out counts as left alone.
            let picks = (EdgeSuggester.edges + EdgeSuggester.corners).map {
                EdgeSuggester.Pick(zone: $0, choice: (try? content.value(String.self, forProperty: $0.rawValue)) ?? EdgeSuggester.none)
            }
            let kept = EdgeSuggester.bindings(picks, pairs: pairs, singles: singles)
            for pick in picks {
                guard let binding = kept[pick.zone] else {
                    print("  \(pick.zone.rawValue): nothing\(pick.choice == EdgeSuggester.none ? "" : "  (dropped: \(pick.choice))")")
                    continue
                }
                let keys = pick.zone.isCorner ? binding.tap.value : "\(binding.backward.value) / \(binding.forward.value)"
                print("  \(pick.zone.rawValue): \(binding.name)  [\(keys)]")
            }
        } catch {
            print("  failed: \(error)")
        }
    }

    /// The shape of an answer: a pair for each edge and a command for each
    /// corner. Every field can only hold a label from its list or "none", so
    /// the model can't make one up. No field is free text: given one, the model
    /// kept writing and never finished.
    @available(macOS 26.4, *)
    private static func schema(pairs: [EdgeSuggester.Pair], singles: [EdgeSuggester.Candidate]) throws -> GenerationSchema {
        let pair = DynamicGenerationSchema(name: "Pair", anyOf: pairs.map(\.label) + [EdgeSuggester.none])
        let command = DynamicGenerationSchema(name: "Command", anyOf: singles.map(\.label) + [EdgeSuggester.none])
        let layout = DynamicGenerationSchema(
            name: "Layout",
            properties: EdgeSuggester.edges.map { .init(name: $0.rawValue, schema: .init(referenceTo: "Pair")) }
                + EdgeSuggester.corners.map { .init(name: $0.rawValue, schema: .init(referenceTo: "Command")) })
        return try GenerationSchema(root: layout, dependencies: [pair, command])
    }
}
#endif
