"""一键导出 iPhone 配对文件 (pairingfile.plist) 并自动开启本机无线调试支持。

用法：用 USB 数据线连接 iPhone，解锁并信任此电脑，运行本脚本即可。
导出的 pairingfile.plist 发送到 iPhone（如通过微信文件传输助手 / iCloud / 隔空投送），
在「虚拟定位开关」App 中导入一次即可彻底脱离数据线。
"""

from __future__ import annotations

import asyncio
import plistlib
import subprocess
import sys
from pathlib import Path

from pymobiledevice3 import usbmux
from pymobiledevice3.lockdown import create_using_usbmux

OUTPUT_DIR = Path(__file__).resolve().parent / "output"


async def export_pairing() -> Path:
    devices = await usbmux.select_devices_by_connection_type(connection_type="USB")
    if not devices:
        raise RuntimeError("未检测到通过 USB 连接的 iPhone，请插紧数据线并解锁屏幕后重试。")

    dev = devices[0]
    udid = dev.serial
    print(f"[1/3] 检测到设备 UDID: {udid}，正在建立信任与配对...")

    lockdown = await create_using_usbmux(serial=udid, autopair=True)
    try:
        name = lockdown.display_name or "iPhone"
        version = lockdown.product_version or "未知"
        print(f"      设备名称: {name} | iOS 版本: {version}")

        # 开启无线 Lockdown 连接（通过 LocalDevVPN 10.7.0.1 本机回环必须开启）
        print("[2/3] 正在为设备启用无线调试回环支持 (EnableWifiConnections)...")
        try:
            await lockdown.set_value(
                True,
                domain="com.apple.mobile.wireless_lockdown",
                key="EnableWifiConnections",
            )
            print("      已开启无线调试回环支持。")
        except Exception as exc:
            print(f"      提示：自动设置无线开关返回异常（若已开启可忽略）：{exc}")

        if not lockdown.pair_record:
            await lockdown.fetch_pair_record()
        if not lockdown.pair_record:
            raise RuntimeError("未能读取到设备配对记录，请在手机上点击“信任此电脑”并输入密码后重试。")

        record = dict(lockdown.pair_record)
        record.setdefault("UDID", udid)

        OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
        out_file = OUTPUT_DIR / f"pairingfile_{udid[:8]}.plist"
        out_file.write_bytes(plistlib.dumps(record, fmt=plistlib.FMT_XML))

        print(f"[3/3] 导出成功！文件路径：\n      {out_file}")
        return out_file
    finally:
        await lockdown.close()


def main() -> None:
    print("=" * 56)
    print("  iOS 脱离线虚拟定位 - 配对文件一键导出工具")
    print("=" * 56)
    try:
        out_file = asyncio.run(export_pairing())
        print("\n下一步操作：")
        print("1. 将打开的文件夹中的 .plist 文件发送到你的 iPhone（微信/iCloud 等）")
        print("2. 在 iPhone 上用“文件”App 保存它")
        print("3. 打开 iPhone 上的「虚拟定位开关」App 并导入该文件即可彻底脱离数据线！")
        try:
            subprocess.Popen(["explorer", "/select,", str(out_file)])
        except Exception:
            pass
    except Exception as exc:
        print(f"\n[失败] {exc}")
        sys.exit(1)


if __name__ == "__main__":
    main()
