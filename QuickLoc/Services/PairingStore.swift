import Foundation

/// 管理用户导入的 iPhone 配对文件 (.plist / .mobiledevicepairing)
final class PairingStore: ObservableObject {
    @Published private(set) var hasPairingFile: Bool = false
    @Published private(set) var pairingFileName: String = ""

    private let fileName = "pairingfile.plist"

    var pairingFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent(fileName)
    }

    init() {
        refresh()
    }

    func refresh() {
        let exists = FileManager.default.fileExists(atPath: pairingFileURL.path)
        hasPairingFile = exists
        pairingFileName = exists ? (UserDefaults.standard.string(forKey: "QuickLoc.PairingName") ?? fileName) : ""
    }

    func importPairingFile(from sourceURL: URL) throws {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let data = try Data(contentsOf: sourceURL)
        // 基本校验：必须是有效的 plist（包含配对证书或 UDID 关键字段）
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = plist as? [String: Any],
              dict["HostCertificate"] != nil || dict["RootCertificate"] != nil || dict["UDID"] != nil else {
            throw NSError(
                domain: "QuickLoc.Pairing",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "所选文件不是有效的 iOS 配对文件（请导入电脑导出的 pairingfile.plist 或 .mobiledevicepairing）"]
            )
        }

        try data.write(to: pairingFileURL, options: .atomic)
        UserDefaults.standard.set(sourceURL.lastPathComponent, forKey: "QuickLoc.PairingName")
        refresh()
    }

    func removePairingFile() {
        try? FileManager.default.removeItem(at: pairingFileURL)
        UserDefaults.standard.removeObject(forKey: "QuickLoc.PairingName")
        refresh()
    }
}
