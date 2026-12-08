// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// J.A.R.V.I.S. language core: MLX Swift LM running a locally installed, 4-bit quantized model.
// Weights are loaded from the app sandbox only (installed by ModelManager); no downloader is
// linked into the inference path, so generation works in Airplane Mode.

import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers
import ZMFCore

/// Bridges swift-transformers' tokenizer to MLXLMCommon (same mapping as the upstream
/// `#adaptHuggingFaceTokenizer` macro, written out so no macro plugin is required).
struct TransformersTokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer
    func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }
    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?, additionalContext: [String: any Sendable]?) throws -> [Int] {
        do { return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext) }
        catch Tokenizers.TokenizerError.missingChatTemplate { throw MLXLMCommon.TokenizerError.missingChatTemplate }
    }
}

struct LocalTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TransformersTokenizerBridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}

/// Shared single model instance for all 25 departments (spec §5): loaded lazily, unloaded
/// before image or voice inference so only one large model is resident at a time.
actor LLMService {
    static let shared = LLMService()
    private var container: ModelContainer?
    private var loadedID: String?
    private(set) var lastStats: String = ""

    var isLoaded: Bool { container != nil }

    func load(model: ModelDescriptor) async throws {
        if loadedID == model.id, container != nil { return }
        unload()
        let dir = ModelManager.installDirectory(for: model)
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent("config.json").path) else { throw ScreenwritingError.noModel }
        // Keep MLX's buffer cache small on iPhone's unified memory.
        Memory.cacheLimit = 32 * 1024 * 1024
        container = try await loadModelContainer(from: dir, using: LocalTokenizerLoader())
        loadedID = model.id
    }

    func unload() {
        container = nil
        loadedID = nil
        Memory.clearCache()
    }

    func generate(system: String, prompt: String, maxTokens: Int, temperature: Float) async throws -> String {
        guard let c = container else { throw ScreenwritingError.noModel }
        let started = Date()
        let session = ChatSession(c, instructions: system, generateParameters: GenerateParameters(maxTokens: maxTokens, temperature: temperature, topP: 0.9))
        // Qwen3 reasoning is disabled for speed with the documented "/no_think" soft switch.
        let p = (loadedID ?? "").lowercased().contains("qwen3") ? prompt + " /no_think" : prompt
        let out = try await session.respond(to: p)
        let secs = Date().timeIntervalSince(started)
        lastStats = String(format: "%@ · %.1f s · ~%.1f tok/s · peak MLX %.0f MB", loadedID ?? "?", secs,
                           Double(out.count) / 4 / max(secs, 0.01), Double(Memory.peakMemory) / 1_048_576)
        return out
    }
}

/// `TextGenerator` used by ZMFCore's Screenwriter / departments.
struct MLXTextGenerator: TextGenerator {
    let model: ModelDescriptor
    var modelName: String { model.name }
    func generate(system: String, prompt: String, maxTokens: Int, temperature: Float) async throws -> String {
        try await ResourceCoordinator.shared.acquire(.language)
        try await LLMService.shared.load(model: model)
        return try await LLMService.shared.generate(system: system, prompt: prompt, maxTokens: maxTokens, temperature: temperature)
    }
}
