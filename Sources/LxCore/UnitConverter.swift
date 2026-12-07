import Foundation

/// Converts queries like `5 km to mi`, `100f in c` or `1/3 cup as ml`: an amount (any
/// calculator expression), a unit, `to`, `in` or `as`, and a unit of the same kind. A leading
/// `=` is allowed, as with the calculator.
public enum UnitConverter {
  public struct Conversion: Equatable, Sendable {
    public var value: Double
    /// The target unit as typed, e.g. "mi".
    public var unit: String
  }

  /// The converted amount, or nil when the query is not a conversion between known units of
  /// one kind.
  public static func convert(_ query: String) -> Conversion? {
    var query = Substring(query.trimmingCharacters(in: .whitespaces))
    if query.hasPrefix("=") { query = query.dropFirst() }
    let words = query.split(separator: " ", omittingEmptySubsequences: true)
    // Search the connector from the right so `5 in to cm` and `5 cm in in` both work.
    for index in words.indices.reversed() where connectors.contains(words[index].lowercased()) {
      let target = words[(index + 1)...].joined(separator: " ")
      guard let to = unit(target) else { continue }
      let source = words[..<index].joined(separator: " ")
      guard let source = split(source), source.unit.kind == to.kind else { continue }
      let value = to.value(fromBase: source.unit.base(source.amount))
      guard value.isFinite else { return nil }
      return Conversion(value: value, unit: target)
    }
    return nil
  }

  static let connectors: Set<String> = ["to", "in", "as"]

  /// Splits `2*5 km` into its value and unit, preferring the longest unit (`fl oz` over `oz`).
  private static func split(_ text: String) -> (amount: Double, unit: Unit)? {
    for split in text.indices {
      guard let unit = unit(String(text[split...])),
        let value = Calculator.evaluate("=" + text[..<split])
      else { continue }
      return (value, unit)
    }
    return nil
  }

  /// Exact spelling first so `Mb` (megabit) and `MB` differ, then any case.
  static func unit(_ name: String) -> Unit? {
    let name = name.trimmingCharacters(in: .whitespaces)
    return units[name] ?? lowercased[name.lowercased()]
  }

  enum Kind {
    case length, area, volume, mass, temperature, time, speed, data, energy, pressure, angle
  }

  /// `base = value * factor + offset`; only temperatures have an offset.
  struct Unit {
    var kind: Kind
    var factor: Double
    var offset = 0.0

    func base(_ value: Double) -> Double { value * factor + offset }
    func value(fromBase base: Double) -> Double { (base - offset) / factor }
  }

  /// Every spelling of a unit, singular names also with a plural `s`.
  private static let table: [(Kind, Double, [String])] = [
    (.length, 1e-9, ["nm", "nanometer", "nanometre"]),
    (.length, 1e-6, ["µm", "um", "micrometer", "micrometre", "micron"]),
    (.length, 0.001, ["mm", "millimeter", "millimetre"]),
    (.length, 0.01, ["cm", "centimeter", "centimetre"]),
    (.length, 0.1, ["dm", "decimeter", "decimetre"]),
    (.length, 1, ["m", "meter", "metre"]),
    (.length, 1000, ["km", "kilometer", "kilometre"]),
    (.length, 0.0254, ["in", "inch", "inches", "\""]),
    (.length, 0.3048, ["ft", "foot", "feet", "'"]),
    (.length, 0.9144, ["yd", "yard"]),
    (.length, 1609.344, ["mi", "mile"]),
    (.length, 1852, ["nmi", "nautical mile"]),
    (.length, 9.4607304725808e15, ["ly", "light year", "lightyear"]),

    (.area, 1e-6, ["mm2", "mm²"]),
    (.area, 1e-4, ["cm2", "cm²"]),
    (.area, 1, ["m2", "m²", "sqm"]),
    (.area, 100, ["a", "are"]),
    (.area, 10_000, ["ha", "hectare"]),
    (.area, 1e6, ["km2", "km²"]),
    (.area, 0.00064516, ["in2", "in²", "sqin"]),
    (.area, 0.09290304, ["ft2", "ft²", "sqft"]),
    (.area, 0.83612736, ["yd2", "yd²", "sqyd"]),
    (.area, 4046.8564224, ["ac", "acre"]),
    (.area, 2_589_988.110336, ["mi2", "mi²", "sqmi"]),

    (.volume, 1e-6, ["ml", "mL", "milliliter", "millilitre", "cm3", "cm³", "cc"]),
    (.volume, 1e-5, ["cl", "cL", "centiliter", "centilitre"]),
    (.volume, 1e-4, ["dl", "dL", "deciliter", "decilitre"]),
    (.volume, 0.001, ["l", "L", "liter", "litre"]),
    (.volume, 1, ["m3", "m³"]),
    (.volume, 4.92892159375e-6, ["tsp", "teaspoon"]),
    (.volume, 1.478676478125e-5, ["tbsp", "tablespoon"]),
    (.volume, 2.95735295625e-5, ["floz", "fl oz", "fluid ounce"]),
    (.volume, 2.365882365e-4, ["cup"]),
    (.volume, 4.73176473e-4, ["pt", "pint"]),
    (.volume, 9.46352946e-4, ["qt", "quart"]),
    (.volume, 3.785411784e-3, ["gal", "gallon"]),
    (.volume, 1.6387064e-5, ["in3", "in³"]),
    (.volume, 0.028316846592, ["ft3", "ft³"]),

    (.mass, 1e-6, ["mg", "milligram"]),
    (.mass, 0.001, ["g", "gram", "gramme"]),
    (.mass, 1, ["kg", "kilogram", "kilo"]),
    (.mass, 1000, ["t", "tonne", "metric ton"]),
    (.mass, 0.028349523125, ["oz", "ounce"]),
    (.mass, 0.45359237, ["lb", "lbs", "pound"]),
    (.mass, 6.35029318, ["st", "stone"]),
    (.mass, 0.0002, ["ct", "carat"]),

    (.time, 1e-9, ["ns", "nanosecond"]),
    (.time, 1e-6, ["µs", "us", "microsecond"]),
    (.time, 0.001, ["ms", "millisecond"]),
    (.time, 1, ["s", "sec", "second"]),
    (.time, 60, ["min", "minute"]),
    (.time, 3600, ["h", "hr", "hour"]),
    (.time, 86400, ["d", "day"]),
    (.time, 604_800, ["wk", "week"]),
    (.time, 2_629_746, ["mo", "month"]),
    (.time, 31_556_952, ["yr", "year"]),

    (.speed, 1, ["m/s", "mps"]),
    (.speed, 1 / 3.6, ["km/h", "kmh", "kph"]),
    (.speed, 0.44704, ["mph", "mi/h"]),
    (.speed, 1852 / 3600, ["kn", "kt", "knot"]),
    (.speed, 0.3048, ["ft/s", "fps"]),

    (.data, 1 / 8, ["b", "bit"]),
    (.data, 1, ["B", "byte"]),
    (.data, 1e3, ["kB", "KB", "kilobyte"]),
    (.data, 1e6, ["MB", "megabyte"]),
    (.data, 1e9, ["GB", "gigabyte"]),
    (.data, 1e12, ["TB", "terabyte"]),
    (.data, 1e15, ["PB", "petabyte"]),
    (.data, 1024, ["KiB", "kibibyte"]),
    (.data, 1_048_576, ["MiB", "mebibyte"]),
    (.data, 1_073_741_824, ["GiB", "gibibyte"]),
    (.data, 1_099_511_627_776, ["TiB", "tebibyte"]),
    (.data, 1e3 / 8, ["Kb", "kbit", "kilobit"]),
    (.data, 1e6 / 8, ["Mb", "Mbit", "megabit"]),
    (.data, 1e9 / 8, ["Gb", "Gbit", "gigabit"]),
    (.data, 1e12 / 8, ["Tb", "Tbit", "terabit"]),

    (.energy, 1, ["J", "joule"]),
    (.energy, 1000, ["kJ", "kilojoule"]),
    (.energy, 4.184, ["cal", "calorie"]),
    (.energy, 4184, ["kcal", "Cal", "kilocalorie"]),
    (.energy, 3600, ["Wh", "watt hour"]),
    (.energy, 3.6e6, ["kWh", "kilowatt hour"]),
    (.energy, 1055.05585262, ["BTU", "btu"]),

    (.pressure, 1, ["Pa", "pascal"]),
    (.pressure, 100, ["hPa", "mbar", "millibar"]),
    (.pressure, 1000, ["kPa", "kilopascal"]),
    (.pressure, 1e5, ["bar"]),
    (.pressure, 101_325, ["atm", "atmosphere"]),
    (.pressure, 6894.757293168, ["psi"]),
    (.pressure, 133.322387415, ["mmHg", "torr"]),

    (.angle, .pi / 180, ["deg", "degree", "°"]),
    (.angle, 1, ["rad", "radian"]),
    (.angle, .pi / 200, ["grad", "gon"]),
    (.angle, 2 * .pi, ["turn", "rev", "revolution"]),
  ]

  private static let temperatures: [(Double, Double, [String])] = [
    (1, 273.15, ["C", "°C", "celsius"]),
    (5 / 9, 459.67 * 5 / 9, ["F", "°F", "fahrenheit"]),
    (1, 0, ["K", "kelvin"]),
  ]

  static let units: [String: Unit] = {
    var units: [String: Unit] = [:]
    func add(_ unit: Unit, _ names: [String]) {
      for name in names {
        units[name] = units[name] ?? unit
        // Long names (not symbols) also take a plural: miles, inches, light years.
        if name.count > 3, name.allSatisfy({ $0.isLetter || $0 == " " }) {
          let plural = name.hasSuffix("ch") ? name + "es" : name + "s"
          units[plural] = units[plural] ?? unit
        }
      }
    }
    for (kind, factor, names) in table { add(Unit(kind: kind, factor: factor), names) }
    for (factor, offset, names) in temperatures {
      add(Unit(kind: .temperature, factor: factor, offset: offset), names)
    }
    return units
  }()

  /// For any-case lookup; where two units differ only in case (`MB`, `Mb`), the one listed
  /// first wins, so `mb` means megabytes.
  static let lowercased: [String: Unit] = {
    var lowercased: [String: Unit] = [:]
    let order = table.flatMap(\.2) + temperatures.flatMap(\.2)
    for name in order {
      let key = name.lowercased()
      if lowercased[key] == nil { lowercased[key] = units[name] }
    }
    for (name, unit) in units where lowercased[name.lowercased()] == nil {
      lowercased[name.lowercased()] = unit
    }
    return lowercased
  }()
}
