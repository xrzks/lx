import Foundation

/// The system-wide `pmset disablesleep` flag, which keeps the Mac awake even with the lid closed.
public enum SleepSetting {
  /// Whether `pmset -g` output says sleep is disabled. pmset lists `SleepDisabled` only while it
  /// is set, so a missing line means off.
  public static func disabled(inPmset output: String) -> Bool {
    for line in output.split(separator: "\n") {
      let words = line.split(whereSeparator: \.isWhitespace)
      if words.count == 2, words[0] == "SleepDisabled" { return words[1] == "1" }
    }
    return false
  }
}
