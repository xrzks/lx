import Foundation

/// Runs a script or tool off the main thread with a time limit and collects its output.
enum ProcessRunner {
  struct Result: Sendable {
    var status: Int32
    var stdout: String
    var stderr: String
    var timedOut = false
  }

  /// Runs `arguments` through `/usr/bin/env`, so a script's shebang works, with Homebrew's
  /// and `~/.local/bin` added to PATH. Cancelling the calling task terminates the process.
  static func run(_ arguments: [String], timeout: Double = 10) async -> Result {
    let job = Job(arguments)
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          continuation.resume(returning: job.run(timeout: timeout))
        }
      }
    } onCancel: {
      job.terminate()
    }
  }

  static let environment: [String: String] = {
    var env = ProcessInfo.processInfo.environment
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"]
    env["PATH"] = (extra + [env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"]).joined(separator: ":")
    return env
  }()
}

/// One process run; the lock guards against terminating it before it was launched.
private final class Job: @unchecked Sendable {
  private let process = Process()
  private let lock = NSLock()
  private var launched = false
  private var cancelled = false

  init(_ arguments: [String]) {
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    process.environment = ProcessRunner.environment
    process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
    process.standardInput = FileHandle.nullDevice
  }

  func terminate() {
    lock.lock()
    defer { lock.unlock() }
    cancelled = true
    if launched && process.isRunning { process.terminate() }
  }

  func run(timeout: Double) -> ProcessRunner.Result {
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    lock.lock()
    if cancelled {
      lock.unlock()
      return .init(status: -1, stdout: "", stderr: "cancelled")
    }
    do {
      try process.run()
      launched = true
      lock.unlock()
    } catch {
      lock.unlock()
      return .init(status: -1, stdout: "", stderr: error.localizedDescription)
    }

    // Both pipes are drained at once, so a chatty stderr cannot block the process.
    let output = Output()
    let group = DispatchGroup()
    DispatchQueue.global().async(group: group) {
      output.stdout = out.fileHandleForReading.readDataToEndOfFile()
    }
    DispatchQueue.global().async(group: group) {
      output.stderr = err.fileHandleForReading.readDataToEndOfFile()
    }
    var timedOut = false
    if group.wait(timeout: .now() + timeout) == .timedOut {
      timedOut = true
      process.terminate()
      if group.wait(timeout: .now() + 1) == .timedOut {
        kill(process.processIdentifier, SIGKILL)
        // A child that outlives it may still hold the pipes open; give up on the output.
        process.waitUntilExit()
        return .init(status: -1, stdout: "", stderr: "", timedOut: true)
      }
    }
    process.waitUntilExit()
    return .init(
      status: process.terminationStatus, stdout: String(decoding: output.stdout, as: UTF8.self),
      stderr: String(decoding: output.stderr, as: UTF8.self), timedOut: timedOut)
  }

  private final class Output: @unchecked Sendable {
    var stdout = Data()
    var stderr = Data()
  }
}
