import Foundation
import IDevice
import Darwin

/// 脱离数据线的本机 iOS 虚拟定位引擎
///
/// 通过 LocalDevVPN / StosVPN 建立的本地回环 IP（默认 10.7.0.1:62078）
/// + 用户导入的配对文件 (pairingfile.plist) 连接本机 CoreDeviceProxy -> RSD -> DVT LocationSimulation。
final class LocationTunnelManager: ObservableObject {
    @Published private(set) var isSpoofing: Bool = false
    @Published private(set) var isBusy: Bool = false
    @Published private(set) var statusMessage: String = "就绪：请先确保已导入配对文件并开启 LocalDevVPN。"
    @Published private(set) var lastError: String? = nil

    private let queue = DispatchQueue(label: "com.quickloc.tunnel.queue", qos: .userInitiated)

    // 活跃会话底层句柄（严格仅在 queue 中读写，按逆序释放）
    private var providerHandle: OpaquePointer?
    private var adapterHandle: OpaquePointer?
    private var rsdHandshakeHandle: OpaquePointer?
    private var remoteServerHandle: OpaquePointer?
    private var locationSimHandle: OpaquePointer?

    deinit {
        queue.sync {
            self.releaseAllHandlesLocked()
        }
    }

    /// 开启虚拟定位（传入已纠偏后的 WGS-84 经纬度）
    func startSimulation(
        latitude: Double,
        longitude: Double,
        pairingFileURL: URL,
        hostIP: String = "10.7.0.1"
    ) {
        DispatchQueue.main.async {
            self.isBusy = true
            self.lastError = nil
            self.statusMessage = "正在通过本机隧道连接开发者定位服务..."
        }

        queue.async {
            do {
                self.releaseAllHandlesLocked()
                try self.connectAndOpenSimulationLocked(
                    pairingFilePath: pairingFileURL.path,
                    hostIP: hostIP
                )
                guard let sim = self.locationSimHandle else {
                    throw TunnelError.message("定位模拟句柄初始化失败")
                }
                try self.checkError(location_simulation_set(sim, latitude, longitude), step: "写入虚拟坐标")

                DispatchQueue.main.async {
                    self.isBusy = false
                    self.isSpoofing = true
                    self.lastError = nil
                    self.statusMessage = String(
                        format: "虚拟定位已开启 (WGS-84: %.6f, %.6f)",
                        latitude,
                        longitude
                    )
                }
            } catch {
                self.releaseAllHandlesLocked()
                let msg = Self.friendlyErrorMessage(error)
                DispatchQueue.main.async {
                    self.isBusy = false
                    self.isSpoofing = false
                    self.lastError = msg
                    self.statusMessage = "开启失败：\(msg)"
                }
            }
        }
    }

    /// 关闭虚拟定位并恢复真实 GPS
    func stopSimulation(pairingFileURL: URL, hostIP: String = "10.7.0.1") {
        DispatchQueue.main.async {
            self.isBusy = true
            self.lastError = nil
            self.statusMessage = "正在清除虚拟定位并恢复真实 GPS..."
        }

        queue.async {
            do {
                if let sim = self.locationSimHandle {
                    let errPtr = location_simulation_clear(sim)
                    if errPtr == nil {
                        self.releaseAllHandlesLocked()
                        self.finishStopSuccess()
                        return
                    }
                    idevice_error_free(errPtr)
                    // 原隧道可能已因息屏/后台断开，清理后自动重连执行一次 clear
                    self.releaseAllHandlesLocked()
                }

                try self.connectAndOpenSimulationLocked(
                    pairingFilePath: pairingFileURL.path,
                    hostIP: hostIP
                )
                if let sim = self.locationSimHandle {
                    try self.checkError(location_simulation_clear(sim), step: "恢复真实定位")
                }
                self.releaseAllHandlesLocked()
                self.finishStopSuccess()
            } catch {
                self.releaseAllHandlesLocked()
                let msg = Self.friendlyErrorMessage(error)
                DispatchQueue.main.async {
                    self.isBusy = false
                    self.lastError = msg
                    self.statusMessage = "恢复失败：\(msg)（重启 iPhone 也可立即恢复真实定位）"
                }
            }
        }
    }

    private func finishStopSuccess() {
        DispatchQueue.main.async {
            self.isBusy = false
            self.isSpoofing = false
            self.lastError = nil
            self.statusMessage = "已关闭虚拟定位，手机已恢复真实 GPS。"
        }
    }

    // MARK: - 底层 FFI 建立连接链

    private func connectAndOpenSimulationLocked(pairingFilePath: String, hostIP: String) throws {
        // 1. 读取配对文件
        var pairingPtr: OpaquePointer?
        try pairingFilePath.withCString { cPath in
            try checkError(idevice_pairing_file_read(cPath, &pairingPtr), step: "读取配对文件")
        }
        guard let pairingFile = pairingPtr else {
            throw TunnelError.message("无法读取配对文件内容")
        }

        // 2. 构造 sockaddr_in (hostIP:62078) 并创建 TCP Provider（成功后 pairingFile 被消费）
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(62078).bigEndian
        let inetResult = hostIP.withCString { cIP in
            inet_pton(AF_INET, cIP, &addr.sin_addr)
        }
        guard inetResult == 1 else {
            idevice_pairing_file_free(pairingFile)
            throw TunnelError.message("回环 IP 地址无效：\(hostIP)")
        }

        var providerPtr: OpaquePointer?
        let providerErr: UnsafeMutablePointer<IdeviceFfiError>? = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: idevice_sockaddr.self, capacity: 1) { sockPtr in
                "QuickLoc".withCString { labelPtr in
                    idevice_tcp_provider_new(sockPtr, pairingFile, labelPtr, &providerPtr)
                }
            }
        }
        if let err = providerErr {
            // 若构造失败在消费前返回，避免泄漏（安全提示：仅在地址/标签校验失败时未消费）
            let msg = extractAndFreeError(err)
            throw TunnelError.message("创建本地连接失败：\(msg)")
        }
        guard let provider = providerPtr else {
            throw TunnelError.message("创建本地连接失败（provider 为空）")
        }
        self.providerHandle = provider

        // 3. 连接 CoreDeviceProxy
        var proxyPtr: OpaquePointer?
        try checkError(core_device_proxy_connect(provider, &proxyPtr), step: "连接 CoreDeviceProxy")
        guard let proxy = proxyPtr else {
            throw TunnelError.message("CoreDeviceProxy 连接失败")
        }

        // 4. 获取 RSD 端口并升级为软件 TCP Adapter（注意：create_tcp_adapter 会消费 proxy）
        var rsdPort: UInt16 = 0
        do {
            try checkError(core_device_proxy_get_server_rsd_port(proxy, &rsdPort), step: "读取 RSD 端口")
        } catch {
            core_device_proxy_free(proxy)
            throw error
        }

        var adapterPtr: OpaquePointer?
        try checkError(core_device_proxy_create_tcp_adapter(proxy, &adapterPtr), step: "创建软件隧道 Adapter")
        guard let adapter = adapterPtr else {
            throw TunnelError.message("创建软件隧道失败")
        }
        self.adapterHandle = adapter

        // 5. 连接 RSD 端口并完成 RSD 握手（注意：rsd_handshake_new 会消费 rsdStream）
        var rsdStreamPtr: OpaquePointer?
        try checkError(adapter_connect(adapter, rsdPort, &rsdStreamPtr), step: "连接本机 RSD 服务")
        guard let rsdStream = rsdStreamPtr else {
            throw TunnelError.message("连接 RSD 流失败")
        }

        var handshakePtr: OpaquePointer?
        try checkError(rsd_handshake_new(rsdStream, &handshakePtr), step: "RSD 握手")
        guard let handshake = handshakePtr else {
            throw TunnelError.message("RSD 握手失败")
        }
        self.rsdHandshakeHandle = handshake

        // 6. 建立 DVT RemoteServer
        var remoteServerPtr: OpaquePointer?
        try checkError(
            remote_server_connect_rsd(adapter, handshake, &remoteServerPtr),
            step: "连接 DVT 远程服务"
        )
        guard let remoteServer = remoteServerPtr else {
            throw TunnelError.message("DVT RemoteServer 连接失败")
        }
        self.remoteServerHandle = remoteServer

        // 7. 打开 LocationSimulation 服务
        var locSimPtr: OpaquePointer?
        try checkError(location_simulation_new(remoteServer, &locSimPtr), step: "打开定位模拟服务")
        guard let locSim = locSimPtr else {
            throw TunnelError.message("定位模拟服务初始化失败")
        }
        self.locationSimHandle = locSim
    }

    private func releaseAllHandlesLocked() {
        if let sim = locationSimHandle {
            location_simulation_free(sim)
            locationSimHandle = nil
        }
        if let srv = remoteServerHandle {
            remote_server_free(srv)
            remoteServerHandle = nil
        }
        if let rsd = rsdHandshakeHandle {
            rsd_handshake_free(rsd)
            rsdHandshakeHandle = nil
        }
        if let adapter = adapterHandle {
            if let closeErr = adapter_close(adapter) {
                idevice_error_free(closeErr)
            }
            adapter_free(adapter)
            adapterHandle = nil
        }
        if let provider = providerHandle {
            idevice_provider_free(provider)
            providerHandle = nil
        }
    }

    // MARK: - 错误处理与中文翻译

    private enum TunnelError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            if case let .message(s) = self { return s }
            return nil
        }
    }

    private func checkError(_ err: UnsafeMutablePointer<IdeviceFfiError>?, step: String) throws {
        guard let err else { return }
        let detail = extractAndFreeError(err)
        throw TunnelError.message("\(step)失败：\(detail)")
    }

    private func extractAndFreeError(_ err: UnsafeMutablePointer<IdeviceFfiError>) -> String {
        let code = err.pointee.code
        let text: String
        if let cMsg = err.pointee.message {
            text = String(cString: cMsg)
        } else {
            text = "未知错误 (code=\(code))"
        }
        idevice_error_free(err)
        return text
    }

    private static func friendlyErrorMessage(_ error: Error) -> String {
        let raw = error.localizedDescription
        let lower = raw.lowercased()
        if lower.contains("connection refused") || lower.contains("timed out") || lower.contains("host is down") || lower.contains("unreachable") {
            return "无法连上本机隧道（10.7.0.1）。请确认：① 已连接任意 Wi-Fi；② 已打开 LocalDevVPN / StosVPN；③ 首次导出配对文件时已开启无线调试。"
        }
        if lower.contains("invalid service") || lower.contains("developer") || lower.contains("dvt") {
            return "本机开发者服务未就绪。请确认手机已开启「设置 → 隐私与安全性 → 开发者模式」，且开发者镜像（DDI）已挂载（首次可用电脑版开一次定位自动挂载）。"
        }
        if lower.contains("pair") || lower.contains("tls") || lower.contains("ssl") {
            return "配对认证失败，请重新用电脑导出最新配对文件并导入。（详情：\(raw)）"
        }
        return raw
    }
}
