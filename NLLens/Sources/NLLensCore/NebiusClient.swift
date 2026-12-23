import Foundation

public enum NebiusError: Swift.Error, Equatable {
    case missingAPIKey
    case unauthorized
    case rateLimited
    case serverError(status: Int, message: String)
    case clientError(status: Int, message: String)
    case invalidResponse
    case emptyCompletion
    /// The reply was cut off by the token budget before any answer emerged.
    case truncated

    /// Whether another attempt could plausibly succeed.
    public var isRetryable: Bool {
        switch self {
        case .rateLimited, .serverError:
            return true
        case .missingAPIKey, .unauthorized, .clientError, .invalidResponse,
             .emptyCompletion, .truncated:
            return false
        }
    }

    public var userMessage: String {
        switch self {
        case .missingAPIKey:
            return "No Nebius API key set. Add one in Settings."
        case .unauthorized:
            return "Nebius rejected the API key. Check it in Settings."
        case .rateLimited:
            return "The AI service is busy. Try again in a moment."
        case .serverError(let status, _):
            return "The AI service had a problem (\(status)). Try again shortly."
        case .clientError(_, let message):
            return message.isEmpty ? "The AI service could not handle that request." : message
        case .invalidResponse:
            return "The AI service gave an unexpected answer. Try again."
        case .emptyCompletion:
            return "The model returned nothing. Try again."
        case .truncated:
            return "The model ran out of room before answering. Try a shorter question."
        }
    }
}

public enum ChatRole: String, Sendable, Codable {
    case system, user, assistant
    /// Carries the result of a tool the model asked for.
    case tool
}

/// A function the model may ask to have run.
public struct ToolDefinition: Sendable, Equatable {
    public let name: String
    public let description: String
    /// JSON Schema for the arguments.
    public let parameters: JSONValue

    public init(name: String, description: String, parameters: JSONValue) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}

/// The model asking for a tool to be run.
public struct ToolCall: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// Raw JSON, exactly as the model wrote it. Kept as a string because that
    /// is how it arrives — `arguments` is a JSON-encoded string inside the
    /// JSON body, not a nested object — and because a tool that cannot parse
    /// its own arguments should say so itself.
    public let arguments: String

    public init(id: String, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

/// One reply from the model: an answer, or a request to run tools first.
public struct AssistantTurn: Sendable, Equatable {
    public let text: String
    public let toolCalls: [ToolCall]

    public init(text: String, toolCalls: [ToolCall] = []) {
        self.text = text
        self.toolCalls = toolCalls
    }

    public var wantsTools: Bool { !toolCalls.isEmpty }
}

public enum ChatContent: Sendable, Equatable {
    case text(String)
    /// Base64-encoded image, sent as a data URL.
    case imageBase64(String, mimeType: String)
}

public struct ChatMessage: Sendable, Equatable {
    public var role: ChatRole
    public var content: [ChatContent]
    /// Set on an assistant message that asked for tools.
    public var toolCalls: [ToolCall]
    /// Set on a `.tool` message, tying the result to the request.
    public var toolCallID: String?
    /// The tool's name, which some models use to match the result up.
    public var name: String?

    public init(
        role: ChatRole,
        content: [ChatContent],
        toolCalls: [ToolCall] = [],
        toolCallID: String? = nil,
        name: String? = nil
    ) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.name = name
    }

    /// The model's own turn, replayed back to it. Required: a tool result with
    /// no preceding request is rejected as an orphan.
    public static func assistant(_ turn: AssistantTurn) -> ChatMessage {
        ChatMessage(
            role: .assistant,
            content: turn.text.isEmpty ? [] : [.text(turn.text)],
            toolCalls: turn.toolCalls
        )
    }

    public static func toolResult(
        callID: String, name: String, content: String
    ) -> ChatMessage {
        ChatMessage(
            role: .tool, content: [.text(content)], toolCallID: callID, name: name
        )
    }

    public static func system(_ text: String) -> ChatMessage {
        ChatMessage(role: .system, content: [.text(text)])
    }

    public static func user(_ text: String) -> ChatMessage {
        ChatMessage(role: .user, content: [.text(text)])
    }

    public var hasImage: Bool {
        content.contains {
            if case .imageBase64 = $0 { return true }
            return false
        }
    }
}

public struct ModelInfo: Sendable, Equatable, Identifiable, Codable {
    public let id: String
    public init(id: String) { self.id = id }
}

/// Minimal OpenAI-compatible client for Nebius Token Factory.
public struct NebiusClient: Sendable {
    private let configuration: NebiusConfiguration
    private let transport: any HTTPTransport
    /// Injected so tests do not actually sleep through the backoff.
    private let sleeper: @Sendable (TimeInterval) async throws -> Void

    public init(
        configuration: NebiusConfiguration,
        transport: any HTTPTransport = URLSessionTransport(),
        sleeper: (@Sendable (TimeInterval) async throws -> Void)? = nil
    ) {
        self.configuration = configuration
        self.transport = transport
        self.sleeper = sleeper ?? { seconds in
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
    }

    // MARK: - Chat

    /// Sends a chat completion and returns the assistant's text content.
    public func complete(
        messages: [ChatMessage],
        model: String,
        temperature: Double = 0.2,
        maxTokens: Int = 2048,
        responseFormat: ResponseFormat? = nil
    ) async throws -> String {
        guard configuration.isUsable else { throw NebiusError.missingAPIKey }

        do {
            return try await send(
                messages: messages, model: model, temperature: temperature,
                maxTokens: maxTokens, responseFormat: responseFormat
            )
        } catch let error as NebiusError {
            // Not every hosted model implements `response_format`, and one that
            // does not rejects the whole request. Rather than making the caller
            // know which models support it, drop the constraint and try once
            // more — prompt-level instructions plus `JSONExtraction` still get
            // us structured output most of the time.
            guard responseFormat != nil, case .clientError = error else { throw error }
            return try await send(
                messages: messages, model: model, temperature: temperature,
                maxTokens: maxTokens, responseFormat: nil
            )
        }
    }

    private func send(
        messages: [ChatMessage],
        model: String,
        temperature: Double,
        maxTokens: Int,
        responseFormat: ResponseFormat?
    ) async throws -> String {
        let body = try encodeRequestBody(
            messages: messages,
            model: model,
            temperature: temperature,
            maxTokens: maxTokens,
            responseFormat: responseFormat
        )
        let request = HTTPRequest(
            url: configuration.baseURL.appendingPathComponent("chat/completions"),
            method: "POST",
            headers: configuration.authorization.merging(
                ["Content-Type": "application/json"], uniquingKeysWith: { $1 }
            ),
            body: body,
            timeout: configuration.requestTimeout
        )

        let response = try await sendWithRetry(request)
        return try extractContent(from: response.body)
    }

    /// One turn of a tool-using conversation.
    ///
    /// Kept separate from `complete` rather than folded into it: `complete` is
    /// used by the translate, explain and risk paths, which want a string and
    /// would have to unwrap a turn they can never receive.
    public func turn(
        messages: [ChatMessage],
        model: String,
        tools: [ToolDefinition],
        temperature: Double = 0.2,
        maxTokens: Int = 2048
    ) async throws -> AssistantTurn {
        guard configuration.isUsable else { throw NebiusError.missingAPIKey }

        let body = try encodeRequestBody(
            messages: messages,
            model: model,
            temperature: temperature,
            maxTokens: maxTokens,
            responseFormat: nil,
            tools: tools
        )
        let request = HTTPRequest(
            url: configuration.baseURL.appendingPathComponent("chat/completions"),
            method: "POST",
            headers: configuration.authorization.merging(
                ["Content-Type": "application/json"], uniquingKeysWith: { $1 }
            ),
            body: body,
            timeout: configuration.requestTimeout
        )

        let response = try await sendWithRetry(request)
        return try extractTurn(from: response.body)
    }

    /// Lists available models, so the app can offer a picker instead of
    /// hard-coding a model id that may have been retired.
    public func listModels() async throws -> [ModelInfo] {
        guard configuration.isUsable else { throw NebiusError.missingAPIKey }

        let request = HTTPRequest(
            url: configuration.baseURL.appendingPathComponent("models"),
            method: "GET",
            headers: configuration.authorization,
            body: nil,
            timeout: configuration.requestTimeout
        )
        let response = try await sendWithRetry(request)

        guard
            let root = try JSONSerialization.jsonObject(with: response.body) as? [String: Any],
            let data = root["data"] as? [[String: Any]]
        else {
            throw NebiusError.invalidResponse
        }
        return data.compactMap { ($0["id"] as? String).map(ModelInfo.init(id:)) }
    }

    // MARK: - Transport

    private func sendWithRetry(_ request: HTTPRequest) async throws -> HTTPResponse {
        var lastError: Swift.Error = NebiusError.invalidResponse

        for attempt in 0...max(0, configuration.maxRetries) {
            if attempt > 0 {
                // 0.5s, 1s, 2s … enough to clear a brief 429 without making
                // the user think the app has hung.
                try await sleeper(0.5 * pow(2, Double(attempt - 1)))
            }

            do {
                let response = try await transport.send(request)
                if (200..<300).contains(response.statusCode) {
                    return response
                }
                let error = Self.mapStatus(response.statusCode, body: response.body)
                if !error.isRetryable { throw error }
                lastError = error
            } catch let error as RelayError {
                // The server has decided. Asking again changes nothing.
                throw error
            } catch let error as NebiusError {
                if !error.isRetryable { throw error }
                lastError = error
            } catch {
                // Transport-level failure: worth another attempt.
                lastError = error
            }
        }
        throw lastError
    }

    static func mapStatus(_ status: Int, body: Data) -> NebiusError {
        let message = Self.errorMessage(from: body)
        switch status {
        case 401, 403: return .unauthorized
        case 429: return .rateLimited
        case 400..<500: return .clientError(status: status, message: message)
        default: return .serverError(status: status, message: message)
        }
    }

    /// Pulls a human-readable reason out of an error body.
    ///
    /// Nebius is OpenAI-compatible for requests but not for errors: it returns
    /// `{"detail": "..."}` rather than `{"error": {"message": "..."}}`, and
    /// FastAPI-style validation failures make `detail` an array of objects.
    /// Handling only the OpenAI shape leaves the user staring at a blank
    /// reason exactly when they most need it — a wrong model id, an expired
    /// key — so all three shapes are read.
    static func errorMessage(from body: Data) -> String {
        guard
            let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        else { return "" }

        if let detail = root["detail"] as? String { return detail }
        if let details = root["detail"] as? [[String: Any]] {
            let messages = details.compactMap { $0["msg"] as? String }
            if !messages.isEmpty { return messages.joined(separator: "; ") }
        }
        if let error = root["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }
        if let message = root["message"] as? String { return message }
        return ""
    }

    // MARK: - Codec

    // Wire types for the OpenAI-compatible request body. Modelled with
    // `Codable` rather than `JSONSerialization` because the latter escapes
    // forward slashes with no way to opt out, and a base64 screenshot is full
    // of them.
    private struct WireImageURL: Encodable {
        let url: String
    }

    private struct WirePart: Encodable {
        let type: String
        var text: String?
        var imageURL: WireImageURL?

        enum CodingKeys: String, CodingKey {
            case type, text
            case imageURL = "image_url"
        }
    }

    private enum WireContent: Encodable {
        case string(String)
        case parts([WirePart])

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .string(let value): try container.encode(value)
            case .parts(let value): try container.encode(value)
            }
        }
    }

    private struct WireToolCallFunction: Encodable {
        let name: String
        let arguments: String
    }

    private struct WireToolCall: Encodable {
        let id: String
        let type = "function"
        let function: WireToolCallFunction
    }

    private struct WireMessage: Encodable {
        let role: String
        // Optional because an assistant turn that only asks for tools has no
        // text, and sending an empty string where the API expects none is
        // rejected by some hosted models.
        var content: WireContent?
        var toolCalls: [WireToolCall]?
        var toolCallID: String?
        var name: String?

        enum CodingKeys: String, CodingKey {
            case role, content, name
            case toolCalls = "tool_calls"
            case toolCallID = "tool_call_id"
        }
    }

    private struct WireTool: Encodable {
        let type = "function"
        let function: WireToolFunction

        struct WireToolFunction: Encodable {
            let name: String
            let description: String
            let parameters: JSONValue
        }
    }

    private struct WireRequest: Encodable {
        let model: String
        let messages: [WireMessage]
        let temperature: Double
        let maxTokens: Int
        let responseFormat: ResponseFormat?
        var tools: [WireTool]?
        var toolChoice: String?

        enum CodingKeys: String, CodingKey {
            case model, messages, temperature, tools
            case maxTokens = "max_tokens"
            case responseFormat = "response_format"
            case toolChoice = "tool_choice"
        }
    }

    func encodeRequestBody(
        messages: [ChatMessage],
        model: String,
        temperature: Double,
        maxTokens: Int,
        responseFormat: ResponseFormat? = nil,
        tools: [ToolDefinition] = []
    ) throws -> Data {
        let wireMessages: [WireMessage] = messages.map { message in
            // Text-only messages use the plain string form. Some hosted models
            // reject the array form when there is no image, so only multimodal
            // messages get the parts array.
            guard message.hasImage else {
                let text = message.content.compactMap { part -> String? in
                    if case .text(let value) = part { return value }
                    return nil
                }.joined(separator: "\n")

                let calls = message.toolCalls.map {
                    WireToolCall(
                        id: $0.id,
                        function: WireToolCallFunction(name: $0.name, arguments: $0.arguments)
                    )
                }
                return WireMessage(
                    role: message.role.rawValue,
                    // An assistant turn that only asks for tools carries no
                    // text, and the key is omitted rather than sent empty.
                    content: text.isEmpty && !calls.isEmpty ? nil : .string(text),
                    toolCalls: calls.isEmpty ? nil : calls,
                    toolCallID: message.toolCallID,
                    name: message.name
                )
            }

            let parts = message.content.map { part -> WirePart in
                switch part {
                case .text(let value):
                    return WirePart(type: "text", text: value, imageURL: nil)
                case .imageBase64(let base64, let mimeType):
                    return WirePart(
                        type: "image_url",
                        text: nil,
                        imageURL: WireImageURL(url: "data:\(mimeType);base64,\(base64)")
                    )
                }
            }
            return WireMessage(role: message.role.rawValue, content: .parts(parts))
        }

        let wireTools = tools.map {
            WireTool(function: .init(
                name: $0.name, description: $0.description, parameters: $0.parameters
            ))
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encoder.encode(WireRequest(
            model: model,
            messages: wireMessages,
            temperature: temperature,
            maxTokens: maxTokens,
            responseFormat: responseFormat,
            tools: wireTools.isEmpty ? nil : wireTools,
            // Omitted rather than "auto" when there are no tools: a model that
            // does not do tool calling should see a request it recognises.
            toolChoice: wireTools.isEmpty ? nil : "auto"
        ))
    }

    /// Pulls the answer out of a completion.
    ///
    /// Reasoning models are the complication. They think into a separate
    /// `reasoning_content` field, and when the token budget runs out mid-thought
    /// `content` comes back as an empty string — a successful HTTP 200 carrying
    /// nothing. Reporting that as "the model returned nothing" sends the user
    /// looking for a bug in their question rather than raising the budget, so
    /// truncation is named for what it is, and reasoning text is used as a last
    /// resort rather than thrown away.
    func extractContent(from body: Data) throws -> String {
        guard
            let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
            let choices = root["choices"] as? [[String: Any]],
            let first = choices.first,
            let message = first["message"] as? [String: Any]
        else {
            throw NebiusError.invalidResponse
        }

        if let text = Self.textContent(of: message) { return text }

        // Nothing in `content`. If the reply was cut short, say so.
        let finishReason = first["finish_reason"] as? String
        if finishReason == "length" { throw NebiusError.truncated }

        // Some models put everything in the reasoning channel. Better a
        // verbose answer than none.
        if let reasoning = (message["reasoning_content"] as? String)
            ?? (message["reasoning"] as? String) {
            let trimmed = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        throw NebiusError.emptyCompletion
    }

    /// The reply as a turn: an answer, or a request to run tools.
    ///
    /// Separate from `extractContent` because the empty-content rules invert
    /// once tools are in play. A message with `tool_calls` and no `content` is
    /// the normal, correct shape of "run this first" — treating it as an empty
    /// completion would throw away exactly the replies the loop exists for.
    func extractTurn(from body: Data) throws -> AssistantTurn {
        guard
            let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
            let choices = root["choices"] as? [[String: Any]],
            let first = choices.first,
            let message = first["message"] as? [String: Any]
        else {
            throw NebiusError.invalidResponse
        }

        let calls = Self.toolCalls(of: message)
        let text = Self.textContent(of: message) ?? ""

        if !calls.isEmpty { return AssistantTurn(text: text, toolCalls: calls) }
        if !text.isEmpty { return AssistantTurn(text: text) }

        if (first["finish_reason"] as? String) == "length" { throw NebiusError.truncated }

        if let reasoning = (message["reasoning_content"] as? String)
            ?? (message["reasoning"] as? String) {
            let trimmed = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return AssistantTurn(text: trimmed) }
        }
        throw NebiusError.emptyCompletion
    }

    /// `arguments` arrives as a JSON-encoded *string* inside the JSON body,
    /// not as a nested object, and is passed through untouched — parsing it is
    /// the tool's job, and a tool that cannot read its own arguments gives a
    /// better error than a decoder here could.
    private static func toolCalls(of message: [String: Any]) -> [ToolCall] {
        guard let raw = message["tool_calls"] as? [[String: Any]] else { return [] }

        return raw.compactMap { entry in
            guard let function = entry["function"] as? [String: Any],
                  let name = function["name"] as? String
            else { return nil }

            // An id is required to tie the result back, but some hosted models
            // omit it on a single call rather than fail the request.
            let id = (entry["id"] as? String) ?? "call_\(name)"
            let arguments = (function["arguments"] as? String) ?? "{}"
            return ToolCall(id: id, name: name, arguments: arguments)
        }
    }

    /// Non-empty text from `content`, in whichever shape it arrived.
    private static func textContent(of message: [String: Any]) -> String? {
        if let text = message["content"] as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let parts = message["content"] as? [[String: Any]] {
            let joined = parts.compactMap { $0["text"] as? String }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }
        return nil
    }
}
