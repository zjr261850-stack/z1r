import Foundation

/// 保存的单个固定调研地点
struct SavedLocation: Codable, Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
    var coordSystem: CoordSystem
    var updatedAt: Date?

    static let `default` = SavedLocation(
        name: "天安门（示例地点）",
        latitude: 39.908722,
        longitude: 116.397499,
        coordSystem: .gcj02,
        updatedAt: nil
    )

    var wgs84: (lat: Double, lon: Double) {
        CoordTransform.toWgs84(lat: latitude, lon: longitude, system: coordSystem)
    }
}

enum SavedLocationStore {
    private static let key = "QuickLoc.SavedLocation.v1"

    static func load() -> SavedLocation {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(SavedLocation.self, from: data) else {
            return .default
        }
        return decoded
    }

    static func save(_ location: SavedLocation) {
        var copy = location
        copy.updatedAt = Date()
        if let data = try? JSONEncoder().encode(copy) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
