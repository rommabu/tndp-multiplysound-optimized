import Foundation

// MARK: - Claude via the locally installed Claude Code CLI
//
// Instead of calling the paid Anthropic API with a key, this engine runs the user's own
// `claude` command (Claude Code) in headless print mode. Requests are billed to whatever
// account the user signed in with inside Claude Code (e.g. a Claude Pro / Max plan).
//
//   claude -p --input-format stream-json --output-format stream-json --verbose
//          --model sonnet --system-prompt "…" --tools "" …
//
// The user turn (text + JPEG keyframes as base64 image blocks) is written to stdin as one
// stream-json line; the final `{"type":"result", …}` line on stdout carries the answer.

enum ClaudeCodeError: LocalizedError {
    case notInstalled
    case notLoggedIn(String)
    case usageLimit(String)
    case timedOut(Int)
    case failed(String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled:
            return "Chưa tìm thấy Claude Code trên máy. Cài bằng lệnh: curl -fsSL https://claude.ai/install.sh | bash (hoặc chỉ đường dẫn tới lệnh claude trong Cài đặt AI)."
        case .notLoggedIn(let m):
            return "Claude Code chưa đăng nhập. Mở Terminal, gõ claude rồi /login bằng tài khoản Claude Pro/Max." + (m.isEmpty ? "" : " (\(m))")
        case .usageLimit(let m):
            return "Đã chạm giới hạn sử dụng của gói Claude – đợi tới lượt reset rồi thử lại." + (m.isEmpty ? "" : " (\(m))")
        case .timedOut(let s):
            return "Claude Code không trả lời sau \(s) giây – thử lại hoặc chọn model nhanh hơn (Haiku/Sonnet)."
        case .failed(let m):
            return "Claude Code báo lỗi: \(m)"
        case .badResponse(let m):
            return "Phản hồi Claude không hợp lệ: \(m)"
        }
    }

    static func describe(_ error: Error) -> String {
        if let c = error as? ClaudeCodeError { return c.localizedDescription }
        return OpenAIError.describe(error)
    }

    /// True if another Claude model may succeed (e.g. Opus timed out → try Sonnet).
    static func isRetryableWithOtherModel(_ error: Error) -> Bool {
        if let g = error as? GeminiError, case .badResponse = g { return true }
        guard let c = error as? ClaudeCodeError else { return false }
        switch c {
        case .timedOut, .badResponse: return true
        case .failed(let m): return m.lowercased().contains("model")
        case .notInstalled, .notLoggedIn, .usageLimit: return false
        }
    }

    /// Classify a Claude Code error text (from the result line or stderr).
    static func classify(_ text: String) -> ClaudeCodeError {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = t.lowercased()
        let short = String(t.prefix(300))
        if l.contains("not logged in") || l.contains("/login") || l.contains("invalid api key")
            || l.contains("authentication") || l.contains("oauth") || l.contains("unauthorized")
            || l.contains("credit balance is too low") {
            return .notLoggedIn(short)
        }
        if l.contains("usage limit") || l.contains("limit reached") || l.contains("rate limit")
            || l.contains("rate_limit") || l.contains("overloaded") || l.contains("resets") {
            return .usageLimit(short)
        }
        return .failed(short.isEmpty ? "không rõ lỗi" : short)
    }
}

struct ClaudeCodeClient {
    /// Absolute path to the `claude` executable.
    let executable: URL
    /// Model alias or full id passed to `--model` (sonnet, opus, haiku, claude-…).
    var model: String
    var timeout: TimeInterval = 300

    static let defaultModels = ["sonnet", "opus", "haiku"]

    static func modelLabel(_ id: String) -> String {
        switch id {
        case "sonnet": return "Sonnet (cân bằng nhanh & thông minh, khuyên dùng)"
        case "opus": return "Opus (mạnh nhất, chậm hơn, tốn hạn mức hơn)"
        case "haiku": return "Haiku (nhanh nhất, tiết kiệm hạn mức)"
        default: return id
        }
    }

    // MARK: Locate the CLI

    /// Folders where installers put `claude`. GUI apps don't inherit the user's shell PATH,
    /// so we look in the usual places ourselves before asking a login shell.
    static var candidateDirectories: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/.local/bin",
            "\(home)/.claude/local",
            "\(home)/.claude/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin",
            "\(home)/.volta/bin",
            "\(home)/Library/pnpm",
            "/usr/bin",
        ]
    }

    /// Find the `claude` executable: a user-set path first, then known folders, then the login shell.
    static func locate(customPath: String = "") -> URL? {
        let fm = FileManager.default
        let custom = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty {
            let expanded = (custom as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: expanded, isDirectory: &isDir) {
                let p = isDir.boolValue ? (expanded as NSString).appendingPathComponent("claude") : expanded
                if fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
            }
            return nil
        }
        for dir in candidateDirectories {
            let p = (dir as NSString).appendingPathComponent("claude")
            if fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        }
        // nvm installs live under versioned folders
        let nvm = fm.homeDirectoryForCurrentUser.appendingPathComponent(".nvm/versions/node").path
        if let versions = try? fm.contentsOfDirectory(atPath: nvm) {
            for v in versions.sorted(by: >) {
                let p = "\(nvm)/\(v)/bin/claude"
                if fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
            }
        }
        // The copy of Claude Code bundled inside the Claude desktop app (still needs `claude` + /login once)
        if let bundled = bundledDesktopCopy() { return bundled }
        // Last resort: ask the user's login shell (picks up custom PATH from .zprofile / .zshrc)
        if let out = try? runSync(URL(fileURLWithPath: "/bin/zsh"), ["-lic", "command -v claude"], timeout: 8) {
            let line = out.stdout.split(whereSeparator: \.isNewline).map(String.init)
                .last { $0.hasPrefix("/") } ?? ""
            if !line.isEmpty, fm.isExecutableFile(atPath: line) { return URL(fileURLWithPath: line) }
        }
        return nil
    }

    /// ~/Library/Application Support/Claude/claude-code*/…/claude.app/Contents/MacOS/claude (newest first).
    static func bundledDesktopCopy() -> URL? {
        let fm = FileManager.default
        let base = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude")
        guard let tops = try? fm.contentsOfDirectory(atPath: base.path) else { return nil }
        var found: [(URL, Date)] = []
        for top in tops where top.hasPrefix("claude-code") {
            let root = base.appendingPathComponent(top)
            guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                        options: [.skipsHiddenFiles]) else { continue }
            while let u = e.nextObject() as? URL {
                if e.level > 4 { e.skipDescendants(); continue }
                guard u.lastPathComponent == "claude.app" else { continue }
                e.skipDescendants()
                let bin = u.appendingPathComponent("Contents/MacOS/claude")
                if fm.isExecutableFile(atPath: bin.path) {
                    let d = (try? bin.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    found.append((bin, d))
                }
            }
        }
        return found.max { $0.1 < $1.1 }?.0
    }

    // MARK: Environment

    /// Environment for the child process. ANTHROPIC_API_KEY is removed so Claude Code uses the
    /// subscription the user signed in with (/login) instead of billing a separate API key.
    var childEnvironment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "ANTHROPIC_API_KEY")
        env.removeValue(forKey: "ANTHROPIC_AUTH_TOKEN")
        env.removeValue(forKey: "CLAUDECODE")
        var dirs = [executable.deletingLastPathComponent().path]
        // npm installs use `#!/usr/bin/env node`, so node's folder must be on PATH too
        dirs += ClaudeCodeClient.candidateDirectories
        dirs += (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        var seen = Set<String>()
        env["PATH"] = dirs.filter { seen.insert($0).inserted }.joined(separator: ":")
        env["DISABLE_AUTOUPDATER"] = "1"
        return env
    }

    // MARK: Calls

    func version() async throws -> String {
        let exe = executable
        let env = childEnvironment
        let out = try await Task.detached {
            try ClaudeCodeClient.runSync(exe, ["--version"], env: env, timeout: 20)
        }.value
        let v = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard out.status == 0, !v.isEmpty else {
            throw ClaudeCodeError.failed(out.stderr.isEmpty ? "claude --version thoát mã \(out.status)" : out.stderr)
        }
        return v
    }

    /// Tiny round trip to confirm the CLI is signed in and the model answers.
    func ping() async throws -> TokenUsage? {
        let (_, usage) = try await generate(system: "You are a connectivity check. Reply with exactly: ok",
                                            content: [["type": "text", "text": "Reply with: ok"]])
        return usage
    }

    func generateJSON(system: String, user: String) async throws -> (String, TokenUsage?) {
        try await generate(system: system, content: [["type": "text", "text": user]])
    }

    /// `content` uses Anthropic Messages content blocks: text and base64 image blocks.
    func generate(system: String, content: [[String: Any]]) async throws -> (String, TokenUsage?) {
        let message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": content],
        ]
        var line = try JSONSerialization.data(withJSONObject: message)
        line.append(0x0A)

        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScoreStudio-claude", isDirectory: true)
        try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        // Optional flags are dropped one by one if an older Claude Code doesn't know them.
        var optional: [[String]] = [
            ["--tools", ""],
            ["--strict-mcp-config"],
            ["--no-session-persistence"],
        ]
        let required: [String] = [
            "-p",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--model", model,
            "--max-turns", "1",
            "--system-prompt", system,
            "--disallowedTools", "Bash,Edit,Write,Read,Glob,Grep,WebFetch,WebSearch,NotebookEdit,Task,TodoWrite",
        ]

        let exe = executable
        let env = childEnvironment
        let limit = timeout
        for _ in 0..<(optional.count + 1) {
            let args = required + optional.flatMap { $0 }
            let out = try await ClaudeCodeClient.runCancellable(exe, args, env: env, stdin: line, cwd: workDir, timeout: limit)
            if out.timedOut { throw ClaudeCodeError.timedOut(Int(limit)) }

            if let result = ClaudeCodeClient.resultLine(in: out.stdout) {
                let text = (result["result"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let isError = result["is_error"] as? Bool ?? false
                let subtype = result["subtype"] as? String ?? ""
                if isError || (subtype != "success" && text.isEmpty) {
                    throw ClaudeCodeError.classify(text.isEmpty ? (subtype + " " + out.stderr) : text)
                }
                guard !text.isEmpty else { throw ClaudeCodeError.badResponse("rỗng") }
                return (text, ClaudeCodeClient.usage(from: result))
            }

            let err = out.stderr + "\n" + out.stdout
            if let bad = ClaudeCodeClient.unknownOption(in: err),
               let idx = optional.firstIndex(where: { $0.first == bad }) {
                optional.remove(at: idx)
                continue
            }
            throw ClaudeCodeError.classify(err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                           ? "claude thoát mã \(out.status)" : err)
        }
        throw ClaudeCodeError.failed("bản Claude Code quá cũ – hãy cập nhật bằng lệnh: claude update")
    }

    // MARK: Parsing helpers

    static func resultLine(in stdout: String) -> [String: Any]? {
        for raw in stdout.split(whereSeparator: \.isNewline).reversed() {
            guard raw.contains("\"result\""), let d = raw.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  obj["type"] as? String == "result" else { continue }
            return obj
        }
        return nil
    }

    static func usage(from result: [String: Any]) -> TokenUsage? {
        guard let u = result["usage"] as? [String: Any] else { return nil }
        let input = (u["input_tokens"] as? Int ?? 0)
            + (u["cache_creation_input_tokens"] as? Int ?? 0)
            + (u["cache_read_input_tokens"] as? Int ?? 0)
        let output = u["output_tokens"] as? Int ?? 0
        return TokenUsage(prompt: input, output: output, total: input + output)
    }

    /// "error: unknown option '--tools'" → "--tools"
    static func unknownOption(in text: String) -> String? {
        guard let r = text.range(of: #"unknown option '(--[a-zA-Z-]+)'"#, options: .regularExpression) else { return nil }
        let m = String(text[r])
        guard let q1 = m.firstIndex(of: "'") else { return nil }
        let rest = m[m.index(after: q1)...]
        return String(rest.prefix { $0 != "'" })
    }

    // MARK: Process plumbing

    struct RunOutput {
        var status: Int32
        var stdout: String
        var stderr: String
        var timedOut: Bool
    }

    final class ProcessBox: @unchecked Sendable {
        let lock = NSLock()
        var process: Process?
        var cancelled = false
        func set(_ p: Process) { lock.lock(); process = p; let c = cancelled; lock.unlock(); if c { p.terminate() } }
        func cancel() { lock.lock(); cancelled = true; let p = process; lock.unlock(); if p?.isRunning == true { p?.terminate() } }
    }

    /// Runs the CLI off the main thread; terminates the child if the Swift task is cancelled.
    static func runCancellable(_ exe: URL, _ args: [String], env: [String: String], stdin: Data,
                               cwd: URL, timeout: TimeInterval) async throws -> RunOutput {
        let box = ProcessBox()
        return try await withTaskCancellationHandler {
            let out = try await Task.detached {
                try runSync(exe, args, env: env, stdin: stdin, cwd: cwd, timeout: timeout, box: box)
            }.value
            if Task.isCancelled { throw CancellationError() }
            return out
        } onCancel: {
            box.cancel()
        }
    }

    static func runSync(_ exe: URL, _ args: [String], env: [String: String]? = nil, stdin: Data? = nil,
                        cwd: URL? = nil, timeout: TimeInterval, box: ProcessBox? = nil) throws -> RunOutput {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        if let env { p.environment = env }
        if let cwd { p.currentDirectoryURL = cwd }
        let outPipe = Pipe(), errPipe = Pipe(), inPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = inPipe

        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outData = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }

        do {
            try p.run()
        } catch {
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
            throw ClaudeCodeError.notInstalled
        }
        box?.set(p)
        if let stdin { try? inPipe.fileHandleForWriting.write(contentsOf: stdin) }
        try? inPipe.fileHandleForWriting.close()

        var timedOut = false
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning {
            if Date() > deadline { timedOut = true; p.terminate(); break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        p.waitUntilExit()
        _ = group.wait(timeout: .now() + 5)
        return RunOutput(status: p.terminationStatus,
                         stdout: String(decoding: outData, as: UTF8.self),
                         stderr: String(decoding: errData, as: UTF8.self),
                         timedOut: timedOut)
    }
}

enum ClaudeComposer {
    static func compose(_ req: ComposeRequest, items: [SoundItem], client: ClaudeCodeClient) async throws -> Arrangement {
        let (cat, map) = GeminiComposer.catalog(items, seed: req.seed)
        let (user, _, bpms) = GeminiComposer.buildUserPrompt(req, items: items, catalogJSON: cat)
        let system = GeminiComposer.effectiveSystem + GeminiComposer.jsonFormatInstruction
        let (text, usage) = try await client.generateJSON(system: system, user: user)
        return try GeminiComposer.buildArrangement(
            from: text, req: req, items: items, map: map, bpms: bpms,
            engineLabel: "Claude · \(client.model)", usage: usage
        )
    }
}
