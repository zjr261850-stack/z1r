import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var pairingStore = PairingStore()
    @StateObject private var tunnelManager = LocationTunnelManager()

    @State private var savedLocation: SavedLocation = SavedLocationStore.load()

    // 表单字段
    @State private var nameText: String = ""
    @State private var latText: String = ""
    @State private var lonText: String = ""
    @State private var pasteText: String = ""
    @State private var coordSystem: CoordSystem = .gcj02
    @State private var hostIP: String = UserDefaults.standard.string(forKey: "QuickLoc.HostIP") ?? "10.7.0.1"

    @State private var showFileImporter = false
    @State private var showGuide = false
    @State private var showAdvanced = false
    @State private var toastMessage: String? = nil
    @State private var alertTitle: String = ""
    @State private var alertMessage: String = ""
    @State private var showAlert = false

    @FocusState private var isInputFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    mainSwitchCard
                    pairingCard
                    locationConfigCard
                    helpFooterCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("虚拟定位开关")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { isInputFocused = false }
                }
            }
            .onAppear {
                loadFormFromSaved()
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.propertyList, .xml, .data, .item],
                allowsMultipleSelection: false
            ) { result in
                handlePairingImport(result)
            }
            .alert(alertTitle, isPresented: $showAlert) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
            .sheet(isPresented: $showGuide) {
                SetupGuideSheet()
            }
        }
    }

    // MARK: - 1. 核心自由开关卡片

    private var mainSwitchCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 8) {
                    Circle()
                        .fill(tunnelManager.isSpoofing ? Color.green : Color.gray.opacity(0.5))
                        .frame(width: 10, height: 10)
                    Text(tunnelManager.isSpoofing ? "虚拟定位已开启" : "当前为真实定位")
                        .font(.headline)
                        .foregroundStyle(tunnelManager.isSpoofing ? .green : .primary)
                }
                Spacer()
                Text(savedLocation.coordSystem.shortName)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(.secondarySystemFill))
                    .clipShape(Capsule())
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("当前已保存地点：\(savedLocation.name)")
                    .font(.subheadline.weight(.medium))
                let wgs = savedLocation.wgs84
                Text(String(format: "目标坐标：%.6f, %.6f  (GPS: %.6f, %.6f)",
                            savedLocation.latitude, savedLocation.longitude, wgs.lat, wgs.lon))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Button {
                isInputFocused = false
                toggleSpoofing()
            } label: {
                HStack(spacing: 8) {
                    if tunnelManager.isBusy {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: tunnelManager.isSpoofing ? "location.slash.fill" : "location.fill")
                    }
                    Text(buttonTitle)
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .foregroundStyle(.white)
                .background(buttonColor)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .disabled(tunnelManager.isBusy)

            Text(tunnelManager.statusMessage)
                .font(.caption)
                .foregroundStyle(tunnelManager.lastError == nil ? .secondary : .red)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var buttonTitle: String {
        if tunnelManager.isBusy {
            return tunnelManager.isSpoofing ? "正在恢复真实定位..." : "正在开启虚拟定位..."
        }
        return tunnelManager.isSpoofing ? "关闭虚拟定位（恢复真实）" : "开启虚拟定位"
    }

    private var buttonColor: Color {
        if tunnelManager.isBusy { return .gray }
        return tunnelManager.isSpoofing ? .red : .blue
    }

    // MARK: - 2. 配对文件与通道状态卡片

    private var pairingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(
                    pairingStore.hasPairingFile ? "配对文件已就绪" : "尚未导入配对文件",
                    systemImage: pairingStore.hasPairingFile ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(pairingStore.hasPairingFile ? .green : .orange)

                Spacer()

                Button(pairingStore.hasPairingFile ? "更换文件" : "导入文件") {
                    showFileImporter = true
                }
                .font(.subheadline.weight(.medium))
            }

            if pairingStore.hasPairingFile {
                Text("已加载：\(pairingStore.pairingFileName)（开启前请确认已打开 LocalDevVPN 且连着 Wi-Fi）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("首次需用电脑运行一次导出脚本生成 pairingfile.plist 并导入，之后可彻底脱离电脑使用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 3. 固定地点编辑与保存卡片

    private var locationConfigCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("固定调研地点设置")
                    .font(.headline)
                Spacer()
                Link(destination: URL(string: "https://lbs.amap.com/tools/picker")!) {
                    Label("高德选点", systemImage: "map")
                        .font(.caption.weight(.medium))
                }
            }

            // 快捷粘贴坐标解析
            HStack(spacing: 8) {
                TextField("粘贴坐标，如 116.3975,39.9087", text: $pasteText)
                    .textFieldStyle(.roundedBorder)
                    .font(.subheadline)
                    .focused($isInputFocused)
                Button("解析") {
                    parsePasted()
                }
                .buttonStyle(.bordered)
                .font(.subheadline)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("地点备注")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("例如：调研地点 A", text: $nameText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isInputFocused)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("纬度 (Lat)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("39.908722", text: $latText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline.monospacedDigit())
                        .focused($isInputFocused)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("经度 (Lon)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("116.397499", text: $lonText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline.monospacedDigit())
                        .focused($isInputFocused)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("坐标来源（高德/腾讯/百度需自动纠偏）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("坐标来源", selection: $coordSystem) {
                    ForEach(CoordSystem.allCases) { cs in
                        Text(cs.shortName).tag(cs)
                    }
                }
                .pickerStyle(.segmented)
            }

            HStack {
                Button {
                    isInputFocused = false
                    saveFormLocation()
                } label: {
                    Label("保存固定地点", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(.label))
            }

            if let toast = toastMessage {
                Text(toast)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 4. 使用帮助与高级设置

    private var helpFooterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                showGuide = true
            } label: {
                HStack {
                    Label("首次脱离线配置步骤", systemImage: "questionmark.circle")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }

            Divider()

            DisclosureGroup("高级设置（回环隧道 IP）", isExpanded: $showAdvanced) {
                HStack {
                    Text("本地 VPN IP")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("10.7.0.1", text: $hostIP)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .keyboardType(.numbersAndPunctuation)
                        .onChange(of: hostIP) { _, newValue in
                            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "QuickLoc.HostIP")
                        }
                }
                .padding(.top, 6)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 交互逻辑

    private func loadFormFromSaved() {
        nameText = savedLocation.name
        latText = String(format: "%.6f", savedLocation.latitude)
        lonText = String(format: "%.6f", savedLocation.longitude)
        coordSystem = savedLocation.coordSystem
    }

    private func parsePasted() {
        guard let parsed = CoordTransform.parsePair(pasteText) else {
            presentAlert(title: "无法解析坐标", message: "请粘贴包含纬度和经度的文本，例如：116.3975, 39.9087")
            return
        }
        latText = String(format: "%.6f", parsed.lat)
        lonText = String(format: "%.6f", parsed.lon)
        toastMessage = parsed.swapped
            ? "已解析坐标（自动识别为“经度,纬度”并调整顺序）"
            : "已解析坐标，别忘了点击「保存固定地点」"
    }

    @discardableResult
    private func saveFormLocation() -> SavedLocation? {
        guard let lat = Double(latText.trimmingCharacters(in: .whitespaces)),
              let lon = Double(lonText.trimmingCharacters(in: .whitespaces)),
              (-90.0...90.0).contains(lat),
              (-180.0...180.0).contains(lon) else {
            presentAlert(title: "坐标格式有误", message: "纬度范围 -90~90，经度范围 -180~180，请检查输入。")
            return nil
        }

        let name = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
        let loc = SavedLocation(
            name: name.isEmpty ? "固定调研地点" : name,
            latitude: lat,
            longitude: lon,
            coordSystem: coordSystem,
            updatedAt: Date()
        )
        SavedLocationStore.save(loc)
        savedLocation = loc
        toastMessage = "已保存「\(loc.name)」，下次打开将自动加载"
        return loc
    }

    private func toggleSpoofing() {
        guard pairingStore.hasPairingFile else {
            presentAlert(
                title: "请先导入配对文件",
                message: "点击上方「导入文件」，选择电脑导出的 pairingfile.plist 后即可一键开关。"
            )
            return
        }

        let cleanIP = hostIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetIP = cleanIP.isEmpty ? "10.7.0.1" : cleanIP

        if !tunnelManager.isSpoofing {
            guard let loc = saveFormLocation() else { return }
            let wgs = loc.wgs84
            tunnelManager.startSimulation(
                latitude: wgs.lat,
                longitude: wgs.lon,
                pairingFileURL: pairingStore.pairingFileURL,
                hostIP: targetIP
            )
        } else {
            tunnelManager.stopSimulation(
                pairingFileURL: pairingStore.pairingFileURL,
                hostIP: targetIP
            )
        }
    }

    private func handlePairingImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                try pairingStore.importPairingFile(from: url)
                toastMessage = "配对文件导入成功！"
            } catch {
                presentAlert(title: "导入失败", message: error.localizedDescription)
            }
        case .failure(let error):
            presentAlert(title: "无法打开文件", message: error.localizedDescription)
        }
    }

    private func presentAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        showAlert = true
    }
}

private struct SetupGuideSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("首次配置（仅需一次）") {
                    Label("1. 在手机「设置 → 隐私与安全性」底部开启开发者模式并重启。", systemImage: "1.circle.fill")
                    Label("2. 用电脑运行配套的「导出手机配对文件.bat」，把生成的 .plist 发到手机并导入本 App。", systemImage: "2.circle.fill")
                    Label("3. 在 App Store 免费下载并安装 LocalDevVPN（或 StosVPN）。", systemImage: "3.circle.fill")
                }
                Section("日常脱离数据线使用") {
                    Label("确保手机连接任意 Wi-Fi（或可用局域网）。", systemImage: "wifi")
                    Label("先打开 LocalDevVPN 开关，再回到本 App 一键开启或关闭虚拟定位。", systemImage: "switch.2")
                    Label("如需彻底恢复真实 GPS，可在本 App 点击关闭，或直接重启手机。", systemImage: "arrow.counterclockwise")
                }
            }
            .navigationTitle("脱离线使用指南")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
