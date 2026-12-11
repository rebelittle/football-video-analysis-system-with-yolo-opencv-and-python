import Foundation

/// A color in CIE L*a*b* (D65), where straight-line distance roughly
/// matches how different two colors look. Jersey colors are compared here,
/// not in RGB, so a shaded white jersey still reads as white.
public struct LabColor: Codable, Hashable, Sendable {
    public var l: Double
    public var a: Double
    public var b: Double

    public init(l: Double, a: Double, b: Double) {
        self.l = l
        self.a = a
        self.b = b
    }

    /// From sRGB components in 0...1 (what CoreImage's area average gives).
    public init(red: Double, green: Double, blue: Double) {
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(min(max(red, 0), 1)), g = linear(min(max(green, 0), 1)), bl = linear(min(max(blue, 0), 1))
        // sRGB to XYZ (D65), then normalise by the D65 white point.
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * bl) / 0.95047
        let y = (0.2126729 * r + 0.7151522 * g + 0.0721750 * bl) / 1.0
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * bl) / 1.08883
        func f(_ t: Double) -> Double {
            let e = 216.0 / 24389.0, k = 24389.0 / 27.0
            return t > e ? cbrt(t) : (k * t + 16) / 116
        }
        let fx = f(x), fy = f(y), fz = f(z)
        self.init(l: 116 * fy - 16, a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    /// Back to sRGB 0...1 (for drawing a swatch).
    public var rgb: (red: Double, green: Double, blue: Double) {
        let fy = (l + 16) / 116, fx = fy + a / 500, fz = fy - b / 200
        func inv(_ t: Double) -> Double {
            let e = 216.0 / 24389.0, k = 24389.0 / 27.0
            return t * t * t > e ? t * t * t : (116 * t - 16) / k
        }
        let x = inv(fx) * 0.95047, y = inv(fy), z = inv(fz) * 1.08883
        let r = 3.2404542 * x - 1.5371385 * y - 0.4985314 * z
        let g = -0.9692660 * x + 1.8760108 * y + 0.0415560 * z
        let bl = 0.0556434 * x - 0.2040259 * y + 1.0572252 * z
        func gamma(_ c: Double) -> Double {
            let v = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
            return min(max(v, 0), 1)
        }
        return (gamma(r), gamma(g), gamma(bl))
    }

    /// CIE76 color difference (delta E). About 2 is just noticeable; two
    /// different jersey colors are usually 30 or more apart.
    public func distance(to other: LabColor) -> Double {
        let dl = l - other.l, da = a - other.a, db = b - other.b
        return (dl * dl + da * da + db * db).squareRoot()
    }

    /// Per-channel median, which ignores the odd frame where a player's
    /// torso sample hit grass or another player.
    public static func median(_ colors: [LabColor]) -> LabColor? {
        guard !colors.isEmpty else { return nil }
        func med(_ v: [Double]) -> Double {
            let s = v.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
        return LabColor(l: med(colors.map(\.l)), a: med(colors.map(\.a)), b: med(colors.map(\.b)))
    }

    static func mean(_ colors: [LabColor]) -> LabColor? {
        guard !colors.isEmpty else { return nil }
        let n = Double(colors.count)
        return LabColor(l: colors.map(\.l).reduce(0, +) / n,
                        a: colors.map(\.a).reduce(0, +) / n,
                        b: colors.map(\.b).reduce(0, +) / n)
    }
}

/// A uniform the app has learned, so tracks are split into units by jersey
/// color. At practice it is usually offense in one color and defense in
/// another; for another team's game film it is "us" and "opponent".
public struct JerseyKit: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var color: LabColor
    /// Which roster players can wear it. nil = the other team (not on
    /// this roster), so its players get numbers but no stat credit.
    public var side: PlayerSide?

    public init(id: UUID = UUID(), name: String, color: LabColor, side: PlayerSide?) {
        self.id = id
        self.name = name
        self.color = color
        self.side = side
    }

    /// Whether a roster player may be credited while wearing this kit.
    public func allows(_ player: Player) -> Bool {
        guard let side else { return false }
        return player.side == side || player.side == .both
            || (side == .defense && player.side == .specialTeams)
    }
}

/// Splits per-track jersey colors into two groups when no kits are saved
/// yet (k-means with k = 2, started from the two most different colors, so
/// the result is the same every run).
public enum JerseyClustering {
    public static func twoGroups(_ colors: [LabColor], iterations: Int = 25) -> (centers: [LabColor], labels: [Int]) {
        guard colors.count >= 2 else { return (colors, colors.map { _ in 0 }) }
        var bestPair = (0, 1), bestDistance = -1.0
        for i in colors.indices {
            for j in colors.indices where j > i {
                let d = colors[i].distance(to: colors[j])
                if d > bestDistance { bestDistance = d; bestPair = (i, j) }
            }
        }
        var centers = [colors[bestPair.0], colors[bestPair.1]]
        var labels = Array(repeating: 0, count: colors.count)
        for _ in 0..<iterations {
            let next = colors.map { c in c.distance(to: centers[0]) <= c.distance(to: centers[1]) ? 0 : 1 }
            let moved = next != labels
            labels = next
            for k in 0..<2 {
                if let m = LabColor.mean(zip(colors, labels).filter { $0.1 == k }.map(\.0)) { centers[k] = m }
            }
            if !moved { break }
        }
        return (centers, labels)
    }
}
