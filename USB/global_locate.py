#!/usr/bin/env python3
"""
免越狱备选方案：通过 Apple DVT 开发者通道向 iPhone 注入系统级模拟定位。
适用于有电脑 + USB 数据线的场景，iOS 17+ 需开启「开发者模式」。

依赖：pip install -U pymobiledevice3
启动隧道：sudo pymobiledevice3 remote tunneld（另开终端保持运行）
用法：
  python3 global_locate.py set 26.07451 119.29649 --system gcj02
  python3 global_locate.py clear
  python3 global_locate.py search "福建省福州市鼓楼区三坊七巷"
"""
import argparse
import math
import sys
import subprocess

A = 6378245.0
EE = 0.00669342162296594323


def out_of_china(lat, lon):
    return not (72.004 <= lon <= 137.8347 and 0.8293 <= lat <= 55.8271)


def _tlat(x, y):
    ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * math.sqrt(abs(x))
    ret += (20.0 * math.sin(6.0 * x * math.pi) + 20.0 * math.sin(2.0 * x * math.pi)) * 2.0 / 3.0
    ret += (20.0 * math.sin(y * math.pi) + 40.0 * math.sin(y / 3.0 * math.pi)) * 2.0 / 3.0
    ret += (160.0 * math.sin(y / 12.0 * math.pi) + 320.0 * math.sin(y * math.pi / 30.0)) * 2.0 / 3.0
    return ret


def _tlon(x, y):
    ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * math.sqrt(abs(x))
    ret += (20.0 * math.sin(6.0 * x * math.pi) + 20.0 * math.sin(2.0 * x * math.pi)) * 2.0 / 3.0
    ret += (20.0 * math.sin(x * math.pi) + 40.0 * math.sin(x / 3.0 * math.pi)) * 2.0 / 3.0
    ret += (150.0 * math.sin(x / 12.0 * math.pi) + 300.0 * math.sin(x / 30.0 * math.pi)) * 2.0 / 3.0
    return ret


def wgs84_to_gcj02(lat, lon):
    if out_of_china(lat, lon):
        return lat, lon
    dlat = _tlat(lon - 105.0, lat - 35.0)
    dlon = _tlon(lon - 105.0, lat - 35.0)
    rad = lat / 180.0 * math.pi
    magic = 1.0 - EE * math.sin(rad) ** 2
    sm = math.sqrt(magic)
    dlat = (dlat * 180.0) / ((A * (1.0 - EE)) / (magic * sm) * math.pi)
    dlon = (dlon * 180.0) / (A / sm * math.cos(rad) * math.pi)
    return lat + dlat, lon + dlon


def gcj02_to_wgs84(lat, lon):
    if out_of_china(lat, lon):
        return lat, lon
    wlat, wlon = lat, lon
    for _ in range(6):
        alat, alon = wgs84_to_gcj02(wlat, wlon)
        wlat += lat - alat
        wlon += lon - alon
    return wlat, wlon


def bd09_to_gcj02(lat, lon):
    x, y = lon - 0.0065, lat - 0.006
    z = math.sqrt(x * x + y * y) - 0.00002 * math.sin(y * math.pi * 3000.0 / 180.0)
    theta = math.atan2(y, x) - 0.000003 * math.cos(x * math.pi * 3000.0 / 180.0)
    return z * math.sin(theta), z * math.cos(theta)


def to_wgs84(lat, lon, system):
    if system == "gcj02":
        return gcj02_to_wgs84(lat, lon)
    if system == "bd09":
        return gcj02_to_wgs84(*bd09_to_gcj02(lat, lon))
    return lat, lon


def run_pmd3(*args):
    cmd = [sys.executable, "-m", "pymobiledevice3", "developer", "dvt", "simulate-location", *args]
    subprocess.run(cmd, check=True)


def search(keyword):
    """用 Nominatim 公开地理编码服务按地名查询坐标（返回 WGS-84）"""
    import requests
    r = requests.get(
        "https://nominatim.openstreetmap.org/search",
        params={"q": keyword, "format": "json", "limit": 5, "accept-language": "zh-CN"},
        headers={"User-Agent": "GlobalLocateTool/1.0"},
        timeout=15,
    )
    r.raise_for_status()
    data = r.json()
    if not data:
        print("未找到该地点，请尝试更完整的地址")
        return
    for i, item in enumerate(data):
        print(f"[{i}] {item['display_name']}  WGS84: {item['lat']}, {item['lon']}")


def main():
    parser = argparse.ArgumentParser(description="iOS 系统级模拟定位（DVT 通道）")
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_set = sub.add_parser("set", help="设置虚拟坐标")
    p_set.add_argument("lat", type=float)
    p_set.add_argument("lon", type=float)
    p_set.add_argument("--system", choices=["wgs84", "gcj02", "bd09"], default="gcj02")
    sub.add_parser("clear", help="恢复真实定位")
    p_search = sub.add_parser("search", help="按地名搜索坐标")
    p_search.add_argument("keyword")
    args = parser.parse_args()

    if args.cmd == "search":
        search(args.keyword)
    elif args.cmd == "clear":
        run_pmd3("clear")
        print("已恢复真实定位")
    else:
        lat, lon = to_wgs84(args.lat, args.lon, args.system)
        run_pmd3("set", "--", f"{lat:.7f}", f"{lon:.7f}")
        print(f"已注入 WGS-84 坐标: {lat:.7f}, {lon:.7f}")


if __name__ == "__main__":
    main()
