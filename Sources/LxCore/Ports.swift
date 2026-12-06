import Foundation

/// A process listening on a TCP port, as `lsof` reports it.
public struct Listener: Equatable, Sendable {
  public let pid: Int32
  public let command: String
  /// The addresses it listens on, like `*:3000` or `127.0.0.1:3000`, without duplicates.
  public let addresses: [String]

  public init(pid: Int32, command: String, addresses: [String]) {
    self.pid = pid
    self.command = command
    self.addresses = addresses
  }
}

public enum Ports {
  /// The port a `kill` query asks for: `:3000` or a bare `3000`, within 1–65535.
  public static func port(in query: String) -> Int? {
    var text = query.trimmingCharacters(in: .whitespaces)
    if text.hasPrefix(":") { text.removeFirst() }
    guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }), let port = Int(text),
      (1...65535).contains(port)
    else { return nil }
    return port
  }

  /// The arguments for `lsof` to list the listeners on `port` in its field format.
  public static func lsofArguments(port: Int) -> [String] {
    ["lsof", "-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "pcn"]
  }

  /// Parses `lsof -F pcn` output: a `p` line starts a process, `c` names it, `n` lines are its
  /// addresses; other fields, like the `f` file descriptors, are skipped.
  public static func parse(_ output: String) -> [Listener] {
    var listeners: [Listener] = []
    var pid: Int32?
    var command = ""
    var addresses: [String] = []
    func flush() {
      if let pid { listeners.append(Listener(pid: pid, command: command, addresses: addresses)) }
    }
    for line in output.split(whereSeparator: \.isNewline) {
      let value = String(line.dropFirst())
      switch line.first {
      case "p":
        flush()
        pid = Int32(value)
        command = ""
        addresses = []
      case "c": command = value
      case "n": if !addresses.contains(value) { addresses.append(value) }
      default: break
      }
    }
    flush()
    return listeners
  }
}
