import Foundation

enum Shell {
    struct Result {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    /// 同步执行；超过 timeout 秒会被终止。stderr 一并返回，便于报错。
    static func run(_ path: String, _ args: [String], timeout: TimeInterval? = nil) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return Result(status: -1, stdout: "", stderr: error.localizedDescription) }
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        }
        var errData = Data()
        let errReader = Thread { errData = err.fileHandleForReading.readDataToEndOfFile() }
        errReader.start()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        while !errReader.isFinished { usleep(1000) }
        return Result(status: p.terminationStatus, stdout: String(decoding: data, as: UTF8.self),
                      stderr: String(decoding: errData, as: UTF8.self))
    }

    /// 在后台线程执行，不阻塞调用方
    static func runAsync(_ path: String, _ args: [String], timeout: TimeInterval? = nil) async -> Result {
        await withCheckedContinuation { cont in
            DispatchQueue.global().async { cont.resume(returning: run(path, args, timeout: timeout)) }
        }
    }
}

/// 通过 /usr/bin/security 读写钥匙串。Claude Code 自己也用这个工具存凭证，
/// 条目的访问控制里本来就有它，所以读的时候不会弹授权框。
enum Keychain {
    static func read(service: String, account: String? = nil) -> String? {
        var args = ["find-generic-password", "-s", service]
        if let account { args += ["-a", account] }
        args.append("-w")
        let r = Shell.run("/usr/bin/security", args)
        guard r.status == 0 else { return nil }
        let s = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    @discardableResult
    static func save(service: String, account: String, value: String) -> Bool {
        Shell.run("/usr/bin/security", ["add-generic-password", "-U", "-s", service, "-a", account, "-w", value]).status == 0
    }

    static func delete(service: String, account: String) {
        _ = Shell.run("/usr/bin/security", ["delete-generic-password", "-s", service, "-a", account])
    }
}

enum HTTP {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 30
        return URLSession(configuration: c)
    }()

    static func send(_ request: URLRequest) async throws -> (Int, Data) {
        do {
            let (data, response) = try await session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch let e as URLError {
            throw FetchError("网络错误：\(e.localizedDescription)")
        }
    }

    static func object(_ data: Data) throws -> [String: Any] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FetchError("返回内容无法解析")
        }
        return o
    }

    static func statusError(_ code: Int) -> FetchError {
        code == 429 ? FetchError("请求太频繁，稍后自动重试") : FetchError("接口返回 HTTP \(code)")
    }
}

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path

    static func readJSON(_ path: String) -> [String: Any]? {
        guard let d = FileManager.default.contents(atPath: path) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }
}
