// vision-apple-ai: runs one chat turn on Apple's on-device Foundation Models.
//
// The backend sends an Ollama /api/chat request body on stdin and reads an
// Ollama-shaped reply on stdout (one JSON object, or NDJSON chunks when
// "stream" is true), so the existing Ollama client parses it unchanged.
// A tool call ends the turn: the backend runs the tool and calls again with
// the result in the messages. `--check` prints whether the model is usable.
//
// `--serve` keeps the process for more turns: one request per line on stdin, and after each
// reply a line {"end":0} or {"end":1} with the exit code a single turn would have had. It ends
// with stdin, so it never outlives the app.
//
// A served request gets its own model session, unless it has "session" (ADR-291). "new" starts
// the session that this process keeps, "continue" sends that session only the messages it has not
// read. There is one kept session at most: the app gives every chat a process of its own.

import Foundation
import FoundationModels
import Synchronization

struct ToolRequest: Error {
  let name: String
  let arguments: String
}

struct ForwardedTool: Tool {
  typealias Arguments = GeneratedContent
  let name: String
  let description: String
  let parameters: GenerationSchema
  let answer: @Sendable (ToolRequest) async throws -> String

  func call(arguments: GeneratedContent) async throws -> String {
    try await answer(ToolRequest(name: name, arguments: arguments.jsonString))
  }
}

func emit(_ object: [String: Any]) {
  let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
  FileHandle.standardOutput.write(data + Data("\n".utf8))
}

func text(_ value: Any?) -> String {
  if let string = value as? String { return string }
  if let value, JSONSerialization.isValidJSONObject(value),
    let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
  {
    return String(decoding: data, as: UTF8.self)
  }
  return ""
}

func schema(_ json: [String: Any], _ name: String) -> DynamicGenerationSchema {
  let description = json["description"] as? String
  if let choices = json["enum"] as? [String] {
    return DynamicGenerationSchema(name: name, description: description, anyOf: choices)
  }
  switch json["type"] as? String {
  case "integer": return DynamicGenerationSchema(type: Int.self)
  case "number": return DynamicGenerationSchema(type: Double.self)
  case "boolean": return DynamicGenerationSchema(type: Bool.self)
  case "array":
    return DynamicGenerationSchema(
      arrayOf: schema(json["items"] as? [String: Any] ?? [:], name + "Item"))
  case "object":
    let properties = json["properties"] as? [String: Any] ?? [:]
    let required = Set(json["required"] as? [String] ?? [])
    return DynamicGenerationSchema(
      name: name, description: description,
      properties: properties.keys.sorted().map { key in
        let property = properties[key] as? [String: Any] ?? [:]
        return DynamicGenerationSchema.Property(
          name: key, description: property["description"] as? String,
          schema: schema(property, name + "_" + key), isOptional: !required.contains(key))
      })
  default: return DynamicGenerationSchema(type: String.self)
  }
}

func forwardedTools(
  _ list: [[String: Any]], answer: @escaping @Sendable (ToolRequest) async throws -> String
) throws -> [any Tool] {
  try list.compactMap { entry in
    guard let function = entry["function"] as? [String: Any],
      let name = function["name"] as? String
    else { return nil }
    let root = schema(function["parameters"] as? [String: Any] ?? ["type": "object"], name)
    return ForwardedTool(
      name: name, description: function["description"] as? String ?? name,
      parameters: try GenerationSchema(root: root, dependencies: []), answer: answer)
  }
}

/// System messages become the instructions; the rest becomes a transcript.
func transcript(_ messages: [[String: Any]]) -> (instructions: String, prompt: String) {
  var instructions: [String] = []
  var lines: [String] = []
  for message in messages {
    let content = text(message["content"])
    switch message["role"] as? String {
    case "system": instructions.append(content)
    case "user": lines.append("User: \(content)")
    case "tool":
      let name = text(message["tool_name"] ?? message["name"])
      lines.append("Result of \(name): \(content)")
    default:
      if !content.isEmpty { lines.append("Assistant: \(content)") }
      for call in message["tool_calls"] as? [[String: Any]] ?? [] {
        let function = call["function"] as? [String: Any] ?? [:]
        lines.append("Assistant called \(text(function["name"]))(\(text(function["arguments"])))")
      }
    }
  }
  instructions.append(
    "Tool results in the conversation are already available: use them instead of calling the same tool again. Answer the user in plain sentences, not JSON.")
  return (instructions.joined(separator: "\n\n"), lines.joined(separator: "\n\n"))
}

func check() {
  let model = SystemLanguageModel.default
  if case .unavailable(let reason) = model.availability {
    emit(["available": false, "reason": "\(reason)"])
  } else {
    emit(["available": true])
  }
}

/// One request, read from its Ollama body.
struct Request {
  let stream: Bool
  let options: GenerationOptions
  let instructions: String
  let prompt: String
  let messages: [[String: Any]]
  let tools: [[String: Any]]
  let session: String?

  init(_ body: [String: Any]) {
    stream = body["stream"] as? Bool ?? false
    options = GenerationOptions(
      temperature: (body["options"] as? [String: Any])?["temperature"] as? Double)
    messages = body["messages"] as? [[String: Any]] ?? []
    (instructions, prompt) = transcript(messages)
    tools = body["tools"] as? [[String: Any]] ?? []
    session = body["session"] as? String
  }

  func modelSession(
    answer: @escaping @Sendable (ToolRequest) async throws -> String
  ) throws -> LanguageModelSession {
    LanguageModelSession(
      model: SystemLanguageModel.default, tools: try forwardedTools(tools, answer: answer),
      instructions: Instructions(instructions))
  }
}

/// A line of the reply: a piece of the answer, or its end.
func replyLine(_ content: String, calls: [ToolRequest] = [], done: Bool) -> [String: Any] {
  var message: [String: Any] = ["role": "assistant", "content": content]
  if !calls.isEmpty {
    message["tool_calls"] = calls.map { call in
      let arguments = (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) ?? [:]
      return ["function": ["name": call.name, "arguments": arguments]]
    }
  }
  var line: [String: Any] = [
    "model": "apple-foundation", "created_at": ISO8601DateFormatter().string(from: Date()),
    "message": message, "done": done,
  ]
  if done { line["done_reason"] = "stop" }
  return line
}

/// Runs the model and gives the lines of its answer to `send`, which says if it took the line.
func generate(
  _ session: LanguageModelSession, _ prompt: String, _ options: GenerationOptions, stream: Bool,
  send: ([String: Any]) -> Bool
) async throws {
  guard stream else {
    _ = send(replyLine(try await session.respond(to: prompt, options: options).content, done: true))
    return
  }
  var sent = ""
  for try await snapshot in session.streamResponse(to: prompt, options: options) {
    let content = snapshot.content
    // Compared as bytes: a new combining mark can join the last character already sent, and
    // counting characters walks the whole answer again for every piece.
    let delta =
      content.utf8.starts(with: sent.utf8)
      ? String(decoding: content.utf8.dropFirst(sent.utf8.count), as: UTF8.self) : content
    if delta.isEmpty || send(replyLine(delta, done: false)) { sent = content }
  }
  _ = send(replyLine("", done: true))
}

/// The session of the one chat that this process serves. A tool call does not end the model's
/// answer: the model waits in the tool until the next request brings the result.
final class ChatSession: Sendable {
  private struct State {
    /// The request that waits for its reply. Without one nothing is written.
    var reply: CheckedContinuation<Int32, Never>?
    /// Tool calls without a result; the app has got the first one. The model can make more than
    /// one call at the same time, and the app gets them one by one.
    var calls: [(request: ToolRequest, result: CheckedContinuation<String, any Error>)] = []
    var closed = false
  }

  private let state = Mutex(State())
  private let session = Mutex<LanguageModelSession?>(nil)

  init(_ request: Request) throws {
    let model = try request.modelSession { [weak self] call in
      guard let self else { throw CancellationError() }
      return try await self.result(of: call)
    }
    session.withLock { $0 = model }
  }

  /// Sends the request to the model, or its tool result to the tool that waits.
  func turn(_ request: Request) async -> Int32 {
    await withCheckedContinuation { reply in
      let waiting = state.withLock { state in
        state.reply = reply
        return state.calls.isEmpty ? nil : state.calls.removeFirst()
      }
      if let waiting {
        waiting.result.resume(returning: request.messages.map { text($0["content"]) }.joined(separator: "\n\n"))
        // The next of several calls goes out at once.
        state.withLock { Self.offerCall(&$0) }
      } else if let model = session.withLock({ $0 }) {
        let (prompt, options, stream) = (request.prompt, request.options, request.stream)
        Task {
          do {
            try await generate(model, prompt, options, stream: stream, send: send)
            end(0)
          } catch {
            _ = send(failure(error))
            end(1)
          }
        }
      }
    }
  }

  /// Ends the session: the model gets no more tool results and writes nothing more.
  func close() {
    let calls = state.withLock { state in
      defer { state.calls = [] }
      state.closed = true
      return state.calls
    }
    for call in calls { call.result.resume(throwing: CancellationError()) }
  }

  private func result(of request: ToolRequest) async throws -> String {
    try await withCheckedThrowingContinuation { result in
      let closed = state.withLock { state in
        guard !state.closed else { return true }
        state.calls.append((request, result))
        if state.calls.count == 1 { Self.offerCall(&state) }
        return false
      }
      if closed { result.resume(throwing: CancellationError()) }
    }
  }

  /// Ends the reply with the first waiting tool call, if there is one.
  private static func offerCall(_ state: inout State) {
    guard let call = state.calls.first, let reply = state.reply else { return }
    emit(replyLine("", calls: [call.request], done: true))
    state.reply = nil
    reply.resume(returning: 0)
  }

  private func send(_ line: [String: Any]) -> Bool {
    state.withLock { state in
      guard state.reply != nil else { return false }
      emit(line)
      return true
    }
  }

  private func end(_ code: Int32) {
    state.withLock { state in
      state.reply?.resume(returning: code)
      state.reply = nil
    }
  }
}

func failure(_ error: any Error) -> [String: Any] {
  ["error": "Apple Foundation Models: \(error)"]
}

func turn(_ input: Data, _ chat: inout ChatSession?) async throws -> Int32 {
  guard let body = try JSONSerialization.jsonObject(with: input) as? [String: Any] else {
    emit(["error": "Request body must be a JSON object"])
    return 1
  }
  let request = Request(body)
  if request.session == "continue" {
    guard let chat else {
      emit(["error": "There is no session to continue"])
      return 1
    }
    return await chat.turn(request)
  }
  if request.session == "new" {
    chat?.close()
    let new = try ChatSession(request)
    chat = new
    return await new.turn(request)
  }

  do {
    let session = try request.modelSession { throw $0 }
    try await generate(session, request.prompt, request.options, stream: request.stream) {
      emit($0)
      return true
    }
  } catch let error as LanguageModelSession.ToolCallError {
    guard let call = error.underlyingError as? ToolRequest else { throw error }
    emit(replyLine("", calls: [call], done: true))
  }
  return 0
}

/// One turn and its exit code; a failure is an error line and code 1.
func answer(_ input: Data, _ chat: inout ChatSession?) async -> Int32 {
  do {
    return try await turn(input, &chat)
  } catch {
    emit(failure(error))
    return 1
  }
}

@main
struct VisionAppleAI {
  static func main() async {
    var chat: ChatSession?
    if CommandLine.arguments.contains("--check") {
      check()
    } else if CommandLine.arguments.contains("--serve") {
      while let line = readLine() {
        emit(["end": Int(await answer(Data(line.utf8), &chat))])
      }
    } else {
      exit(await answer(FileHandle.standardInput.readDataToEndOfFile(), &chat))
    }
  }
}
