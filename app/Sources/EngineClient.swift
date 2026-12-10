import Foundation

/// Runs the Python speech engine (engine/server.py) as a child process and talks to it over
/// 127.0.0.1. The engine keeps Whisper warm so each dictation only pays for inference.
final class EngineClient {
    static let port = 47811
    private var process: Process?
    private(set) var ready = false
    var onReadyChange: ((Bool) -> Void)?

    func start() {
        Task.detached { [weak self] in
            guard let self else { return }
            if await self.health() { self.setReady(true); return }  // already running (e.g. from a previous launch)
            self.launch()
            for _ in 0..<2400 {  // ~30 s warm-up; up to 20 min if the model still has to download
                if await self.health() { self.setReady(true); return }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            Log.write("engine did not come up")
        }
    }

    private func setReady(_ r: Bool) {
        ready = r
        DispatchQueue.main.async { self.onReadyChange?(r) }
        Log.write(r ? "engine ready" : "engine down")
    }

    private func launch() {
        let dir = Paths.engine
        let py = dir.appendingPathComponent(".venv/bin/python")
        guard FileManager.default.isExecutableFile(atPath: py.path) else {
            Log.write("engine python missing at \(py.path)")
            return
        }
        let p = Process()
        p.executableURL = py
        p.arguments = [dir.appendingPathComponent("server.py").path]
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["PLADDER_PORT"] = String(Self.port)
        if Store.shared.engine == .fast { env["PLADDER_WARM_FAST"] = "1" }
        p.environment = env
        let logURL = Paths.support.appendingPathComponent("engine.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        p.standardError = try? FileHandle(forWritingTo: logURL)
        p.standardOutput = p.standardError
        p.terminationHandler = { [weak self] proc in
            Log.write("engine exited (\(proc.terminationStatus))")
            self?.setReady(false)
        }
        do { try p.run(); process = p; Log.write("engine launched pid \(p.processIdentifier)") }
        catch { Log.write("engine launch failed: \(error)") }
    }

    func stop() { process?.terminate() }

    func health() async -> Bool {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(Self.port)/health")!)
        req.timeoutInterval = 1
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    struct Result: Decodable { let text: String; let ms: Int?; let command: String? }
    struct Health: Decodable { let ok: Bool; let translate: Bool? }

    /// Whether the translation model is installed (asked once the engine is up).
    private(set) var canTranslate = false

    func refreshCapabilities() async {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(Self.port)/health")!)
        req.timeoutInterval = 2
        if let (d, _) = try? await URLSession.shared.data(for: req), let h = try? JSONDecoder().decode(Health.self, from: d) {
            canTranslate = h.translate ?? false
        }
    }

    func transcribe(_ pcm: Data, engine: Engine, task: String = "transcribe", context: String = "", commands: Bool = false) async throws -> Result {
        var c = URLComponents(string: "http://127.0.0.1:\(Self.port)/transcribe")!
        c.queryItems = [URLQueryItem(name: "engine", value: engine.rawValue), URLQueryItem(name: "task", value: task),
                        URLQueryItem(name: "commands", value: commands ? "1" : "0")]
        var req = URLRequest(url: c.url!)
        req.httpMethod = "POST"
        req.httpBody = pcm
        // Text before the cursor, for Whisper's prompt. Header, not URL: never ends up in a URL log.
        if !context.isEmpty { req.setValue(Data(context.suffix(600).utf8).base64EncodedString(), forHTTPHeaderField: "X-Pladder-Context") }
        req.timeoutInterval = 60
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            let msg = String(data: data, encoding: .utf8) ?? "?"
            throw NSError(domain: "Pladder", code: 2, userInfo: [NSLocalizedDescriptionKey: "Motor-fejl: \(msg)"])
        }
        return try JSONDecoder().decode(Result.self, from: data)
    }
}
