import Foundation

/// 坐标来源体系
enum CoordSystem: String, CaseIterable, Codable, Identifiable {
    case gcj02 = "GCJ02"
    case bd09 = "BD09"
    case wgs84 = "WGS84"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gcj02: return "高德 / 腾讯 (GCJ-02 自动纠偏)"
        case .bd09: return "百度坐标 (BD-09 自动纠偏)"
        case .wgs84: return "国际 GPS (WGS-84 不转换)"
        }
    }

    var shortName: String {
        switch self {
        case .gcj02: return "高德/腾讯"
        case .bd09: return "百度"
        case .wgs84: return "GPS原值"
        }
    }
}

/// 高精度中国区坐标转换与智能文本解析
enum CoordTransform {
    private static let pi = Double.pi
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323
    private static let xPi = Double.pi * 3000.0 / 180.0

    static func outOfChina(lat: Double, lon: Double) -> Bool {
        !(lon >= 72.004 && lon <= 137.8347 && lat >= 0.8293 && lat <= 55.8271)
    }

    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * pi) + 20.0 * sin(2.0 * x * pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * pi) + 40.0 * sin(y / 3.0 * pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * pi) + 320.0 * sin(y * pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(_ x: Double, _ y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * pi) + 20.0 * sin(2.0 * x * pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * pi) + 40.0 * sin(x / 3.0 * pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * pi) + 300.0 * sin(x / 30.0 * pi)) * 2.0 / 3.0
        return ret
    }

    static func wgs84ToGcj02(lat: Double, lon: Double) -> (lat: Double, lon: Double) {
        if outOfChina(lat: lat, lon: lon) { return (lat, lon) }
        var dLat = transformLat(lon - 105.0, lat - 35.0)
        var dLon = transformLon(lon - 105.0, lat - 35.0)
        let radLat = lat / 180.0 * pi
        var magic = sin(radLat)
        magic = 1.0 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1.0 - ee)) / (magic * sqrtMagic) * pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * pi)
        return (lat + dLat, lon + dLon)
    }

    static func gcj02ToWgs84(lat: Double, lon: Double) -> (lat: Double, lon: Double) {
        if outOfChina(lat: lat, lon: lon) { return (lat, lon) }
        var wLat = lat
        var wLon = lon
        for _ in 0..<10 {
            let g = wgs84ToGcj02(lat: wLat, lon: wLon)
            let dLat = g.lat - lat
            let dLon = g.lon - lon
            wLat -= dLat
            wLon -= dLon
            if abs(dLat) < 1e-9 && abs(dLon) < 1e-9 { break }
        }
        return (wLat, wLon)
    }

    static func bd09ToGcj02(lat: Double, lon: Double) -> (lat: Double, lon: Double) {
        let x = lon - 0.0065
        let y = lat - 0.006
        let z = sqrt(x * x + y * y) - 0.00002 * sin(y * xPi)
        let theta = atan2(y, x) - 0.000003 * cos(x * xPi)
        return (z * sin(theta), z * cos(theta))
    }

    static func toWgs84(lat: Double, lon: Double, system: CoordSystem) -> (lat: Double, lon: Double) {
        switch system {
        case .gcj02:
            return gcj02ToWgs84(lat: lat, lon: lon)
        case .bd09:
            let g = bd09ToGcj02(lat: lat, lon: lon)
            return gcj02ToWgs84(lat: g.lat, lon: g.lon)
        case .wgs84:
            return (lat, lon)
        }
    }

    /// 智能解析粘贴的经纬度，自动识别高德/百度常见的“经度,纬度”格式
    static func parsePair(_ text: String) -> (lat: Double, lon: Double, swapped: Bool)? {
        let pattern = #"[-+]?\d+(?:\.\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2,
              let a = Double(ns.substring(with: matches[0].range)),
              let b = Double(ns.substring(with: matches[1].range)) else {
            return nil
        }

        let lat: Double
        let lon: Double
        let swapped: Bool
        if (70.0...140.0).contains(a) && (0.0...55.0).contains(b) {
            lat = b; lon = a; swapped = true
        } else if abs(a) > 90.0 && abs(b) <= 90.0 {
            lat = b; lon = a; swapped = true
        } else {
            lat = a; lon = b; swapped = false
        }

        guard (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else {
            return nil
        }
        return (lat, lon, swapped)
    }
}
