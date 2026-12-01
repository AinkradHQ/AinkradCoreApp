import CoreUI
import Foundation
import Shell
import SwiftUI

/// Which Code Mode tool a transcript row is. Claude names an MCP tool `mcp__ainkrad__ainkrad_run`, other harnesses use the bare name.
enum CodeModeTool: Equatable {
    case run, search

    static func of(_ name: String) -> CodeModeTool? {
        if name == "ainkrad_run" || name.hasSuffix("__ainkrad_run") { return .run }
        if name == "ainkrad_search" || name.hasSuffix("__ainkrad_search") { return .search }
        return nil
    }
}

/// What a finished `ainkrad_run` said: the value, the console lines, the `[N calls, M ms]` footer, and for a failure the
/// message, the line and the Core's refusal code (`error: … (line 3) [rate_limited]`).
struct CodeModeResult: Equatable {
    var value = ""
    var console = ""
    var calls: Int?
    var ms: Int?
    var message: String?
    var line: Int?
    var code: String?

    var footer: String? { calls.map { "[\($0) \($0 == 1 ? "call" : "calls"), \(ms ?? 0) ms]" } }

    static func parse(_ output: String) -> CodeModeResult {
        var r = CodeModeResult()
        var body = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = body.range(of: #"\[(\d+) calls?, (\d+) ms\]$"#, options: .regularExpression) {
            let nums = body[m].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            r.calls = nums.first
            r.ms = nums.last
            body = String(body[..<m.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let c = body.range(of: "\nconsole:\n") {
            r.console = String(body[c.upperBound...])
            body = String(body[..<c.lowerBound])
        }
        if body.hasPrefix("{"), let d = body.data(using: .utf8),
            let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let code = o["code"] as? String
        {
            // A refusal as JSON (`{"code":"not_available","message":…}`): said in words, never as raw JSON.
            r.code = code
            r.message = o["message"] as? String
            return r
        }
        if body.hasPrefix("error: ") {
            var msg = String(body.dropFirst(7))
            if let m = msg.range(of: #" \[([a-z_]+)\]$"#, options: .regularExpression) {
                r.code = String(msg[m]).trimmingCharacters(in: CharacterSet(charactersIn: " []"))
                msg = String(msg[..<m.lowerBound])
            }
            if let m = msg.range(of: #" \(line (\d+)\)$"#, options: .regularExpression) {
                r.line = Int(msg[m].filter(\.isNumber))
                msg = String(msg[..<m.lowerBound])
            }
            r.message = msg
        } else {
            r.value = body
        }
        return r
    }

    /// One short line of the answer for the collapsed row.
    var summary: String {
        if let code { return CodeModeWords.refusal(code) }
        if let message { return message }
        let first = value.split(separator: "\n").first.map(String.init) ?? ""
        return first.isEmpty || first == "null" ? "Finished" : String(first.prefix(120))
    }
}

/// An `ainkrad_run` script or an `ainkrad_search` call as one compact row: closed it says what it did and how long it took,
/// open it shows the script and what came back. A refusal says why in words. Bodies of operations never show here.
struct CodeModeCard: View {
    enum Status: Equatable {
        case running
        case done
        case failed
    }
    let tool: CodeModeTool
    /// The script, or the search words.
    let summary: String
    let status: Status
    let output: String
    let durationMs: Int?
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.sessionOver) private var over

    private var result: CodeModeResult { CodeModeResult.parse(output) }
    private var title: String {
        switch (tool, status) {
        case (.run, .running): "Running on Ainkrad"
        case (.run, .done): "Ran on Ainkrad"
        case (.run, .failed): "Ainkrad didn't run it"
        case (.search, .running): "Searching Ainkrad for"
        case (.search, .done): "Searched Ainkrad for"
        case (.search, .failed): "Ainkrad search failed for"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StepLine(
                symbol: tool == .run ? "curlybraces" : "magnifyingglass", verb: title,
                target: status == .running ? "" : (tool == .search ? "“\(summary)”" : result.summary),
                failed: status == .failed, mono: tool == .search,
                toggle: { withAnimation(reduce ? nil : Motion.out(Motion.ui)) { expanded.toggle() } }, open: expanded,
                help: tool == .run ? "An AI session ran a script" : "An AI session searched the operations"
            ) {
                trailing
            }
            if expanded { StepWell { detail }.transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s1))) }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(status == .running ? "" : result.summary)")
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            if tool == .run, !summary.isEmpty { block("Script", summary) }
            if tool == .search, !summary.isEmpty { block("Looked for", summary) }
            if status == .failed, let code = result.code {
                Label(CodeModeWords.refusal(code), systemImage: "exclamationmark.square")
                    .coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if status == .failed, result.code == nil, let m = result.message {
                block("What it said", m + (result.line.map { " (line \($0))" } ?? ""))
            } else if status == .done, !result.value.isEmpty, result.value != "null" {
                block(tool == .run ? "Result" : "Found", result.value)
            }
            if !result.console.isEmpty { block("Console", result.console) }
        }
        .codeWell()
        .textSelection(.enabled)
        .agentCopyMenu(summary)
    }

    private func block(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(label).coreFont(size: ThreadText.meta, weight: .semibold).foregroundStyle(ThreadInk.ink3)
            FoldedOutput(text: text)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch status {
        case .running where over: Text("stopped")
        case .running: CoreWorkingBar(width: 44)
        case .done, .failed:
            Text(result.footer ?? durationMs.map { "\(coreDecimal(Double($0) / 1000, 1)) s" } ?? "")
        }
    }
}
