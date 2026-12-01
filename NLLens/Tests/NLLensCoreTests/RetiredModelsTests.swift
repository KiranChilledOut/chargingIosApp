import Foundation
import XCTest
@testable import NLLensCore

/// Nebius retires models without rerouting them. On November 9, 2026 that
/// took out both text models this app shipped with, and every translation
/// failed. A retired id must never be asked again — default or chosen in
/// Settings — and the next retirement must mend itself.
final class RetiredModelsTests: XCTestCase {

    // MARK: - What Nebius retired

    func testTheModelsRetiredInNovemberAreAskedUnderTheirReplacements() {
        XCTAssertEqual(RetiredModels.current("deepseek-ai/DeepSeek-V4.1-Flash"), "deepseek-ai/DeepSeek-V4.1-Flash-1017")
        XCTAssertEqual(RetiredModels.current("Qwen/Qwen3-235B-A22B-Instruct-2507"), "Qwen/Qwen3-30B-A3B-Instruct-2507")
        XCTAssertEqual(RetiredModels.current("deepseek-ai/DeepSeek-V4-Flash-0731"), "deepseek-ai/DeepSeek-V4.1-Flash-1017")
        XCTAssertEqual(RetiredModels.current(" deepseek-ai/DeepSeek-V4.1-Flash "), "deepseek-ai/DeepSeek-V4.1-Flash-1017",
                       "a pasted id with spaces is the same id")
        XCTAssertEqual(RetiredModels.current("google/gemma-3-27b-it"), "google/gemma-3-27b-it", "still served")
        XCTAssertEqual(RetiredModels.current(""), "")
    }

    func testNoDefaultIsARetiredModel() {
        let defaults = [NebiusConfiguration.defaultTextModel, NebiusConfiguration.defaultVisionModel]
            + NebiusConfiguration.defaultTextBackups + NebiusConfiguration.defaultVisionBackups
        for model in defaults {
            XCTAssertEqual(RetiredModels.current(model), model, "\(model) is retired")
        }
    }

    func testEveryReplacementIsItselfCurrent() {
        for (_, replacement) in RetiredModels.replacements {
            XCTAssertNil(RetiredModels.replacements[replacement], "\(replacement) is itself retired: point at its successor")
        }
    }

    func testAChainNeverAsksARetiredModel() async throws {
        // What an install that chose its models before November holds.
        let chain = ModelChain(primary: "deepseek-ai/DeepSeek-V4.1-Flash",
                               backups: ["Qwen/Qwen3-235B-A22B-Instruct-2507", "deepseek-ai/DeepSeek-V4.1-Flash-1017"])
        XCTAssertEqual(chain.models, ["deepseek-ai/DeepSeek-V4.1-Flash-1017", "Qwen/Qwen3-30B-A3B-Instruct-2507"],
                       "the old id and its replacement are one model, asked once")

        let asked = try await ModelFallback.run(chain: chain) { model in model }
        XCTAssertEqual(asked.value, "deepseek-ai/DeepSeek-V4.1-Flash-1017", "the first call goes to the live model")
        XCTAssertFalse(asked.usedFallback)
    }

    // MARK: - The next retirement

    func testASuccessorIsTheNamedReplacementOrTheNewestDatedRelease() {
        let available: Set<String> = [
            "deepseek-ai/DeepSeek-V4.1-Flash-1017", "deepseek-ai/DeepSeek-V4.1-Flash-1017-fast",
            "Qwen/Qwen3-30B-A3B-Instruct-2507", "vendor/Model-0213", "vendor/Model-0907", "solo/Thing-fast",
        ]
        XCTAssertEqual(ModelRepair.successor(of: "deepseek-ai/DeepSeek-V4.1-Flash", in: available),
                       "deepseek-ai/DeepSeek-V4.1-Flash-1017", "dated, not the differently priced fast tier")
        XCTAssertEqual(ModelRepair.successor(of: "Qwen/Qwen3-235B-A22B-Instruct-2507", in: available),
                       "Qwen/Qwen3-30B-A3B-Instruct-2507", "the one Nebius named")
        XCTAssertEqual(ModelRepair.successor(of: "vendor/Model", in: available), "vendor/Model-0907", "the newest")
        XCTAssertEqual(ModelRepair.successor(of: "solo/Thing", in: available), "solo/Thing-fast",
                       "a variant only when it is all there is")
        XCTAssertNil(ModelRepair.successor(of: "gone/Entirely", in: available), "nothing is guessed")
        XCTAssertNil(ModelRepair.successor(of: "vendor/Mod", in: available), "a name is not a prefix of another")
    }

    func testAVanishedModelIsSwappedAndRemembered() throws {
        var learned = LearnedModels()
        let available: Set<String> = ["vendor/Model-0907", "google/gemma-3-27b-it"]
        let swaps = learned.learn(available: available,
                                  inUse: ["vendor/Model", "google/gemma-3-27b-it", "gone/Entirely", ""])
        XCTAssertEqual(swaps, [ModelSwap(from: "vendor/Model", to: "vendor/Model-0907")])
        XCTAssertEqual(learned.resolve("vendor/Model"), "vendor/Model-0907")
        XCTAssertEqual(learned.resolve("gone/Entirely"), "gone/Entirely", "no successor: left for the backups")
        XCTAssertEqual(learned.resolve("deepseek-ai/DeepSeek-V4.1-Flash"), "deepseek-ai/DeepSeek-V4.1-Flash-1017",
                       "Nebius's own table still applies")

        // It survives being stored.
        let stored = try JSONDecoder().decode(LearnedModels.self, from: JSONEncoder().encode(learned))
        XCTAssertEqual(stored, learned)
    }

    func testAnEmptyListChangesNothing() {
        var learned = LearnedModels()
        XCTAssertTrue(learned.learn(available: [], inUse: ["vendor/Model"]).isEmpty,
                      "a failed or filtered listing says nothing about any model")
        XCTAssertEqual(learned, LearnedModels())
    }

    func testAShortNameFitsOnScreen() {
        XCTAssertEqual(ModelSwap.shortName("deepseek-ai/DeepSeek-V4.1-Flash-1017"), "DeepSeek-V4.1-Flash-1017")
        XCTAssertEqual(ModelSwap.shortName("plain"), "plain")
    }
}
