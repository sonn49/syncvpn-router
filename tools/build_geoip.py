#!/usr/bin/env python3
"""Маленький geoip-файл для роутера: только нужные страны из полного geoip.dat.

Полный geoip.dat (Loyalsoldier, его же несут Happ/INCY) весит мегабайты и на роутер не
нужен: подписка роутера ссылается только на `ext:syncvpn-geoip.dat:<tag>` (сейчас `ru`).
Формат — protobuf GeoIPList { repeated GeoIP entry = 1 }, GeoIP { string country_code = 1; ... }:
нужные записи копируем байт в байт, без зависимостей.

    python build_geoip.py <geoip.dat> <out.dat> ru [private ...]
"""
import sys


def varint(buf, i):
    shift = value = 0
    while True:
        b = buf[i]
        i += 1
        value |= (b & 0x7F) << shift
        if b < 0x80:
            return value, i
        shift += 7


def encode_varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        out.append(b | 0x80 if n else b)
        if not n:
            return bytes(out)


def skip_field(buf, i, wire_type):
    if wire_type == 0:  # varint
        _, i = varint(buf, i)
        return i
    if wire_type == 1:  # 64-bit
        if i + 8 > len(buf):
            raise ValueError(f"truncated 64-bit field at {i}")
        return i + 8
    if wire_type == 2:  # length-delimited
        size, i = varint(buf, i)
        if i + size > len(buf):
            raise ValueError(f"truncated length-delimited field at {i}")
        return i + size
    if wire_type == 5:  # 32-bit
        if i + 4 > len(buf):
            raise ValueError(f"truncated 32-bit field at {i}")
        return i + 4
    raise ValueError(f"unsupported protobuf wire type {wire_type} at {i}")


def entries(buf):
    i = 0
    while i < len(buf):
        key, i = varint(buf, i)
        field_num, wire_type = key >> 3, key & 0x07
        if field_num == 1 and wire_type == 2:
            size, i = varint(buf, i)
            if i + size > len(buf):
                raise ValueError(f"truncated entry at {i}")
            yield buf[i:i + size]
            i += size
        else:
            i = skip_field(buf, i, wire_type)


def country_code(entry):
    i = 0
    while i < len(entry):
        key, i = varint(entry, i)
        field_num, wire_type = key >> 3, key & 0x07
        if field_num == 1 and wire_type == 2:
            size, i = varint(entry, i)
            if i + size > len(entry):
                raise ValueError(f"truncated country_code at {i}")
            return entry[i:i + size].decode("utf-8", errors="replace").lower()
        i = skip_field(entry, i, wire_type)
    return None


def main():
    sys.stdout.reconfigure(encoding="utf-8")
    src, dst, *tags = sys.argv[1:]
    want = {t.lower() for t in tags}
    with open(src, "rb") as f:
        buf = f.read()
    out = bytearray()
    found = set()
    for e in entries(buf):
        cc = country_code(e)
        if cc in want:
            out += b"\x0a" + encode_varint(len(e)) + e
            found.add(cc)
    missing = want - found
    if missing:
        sys.exit(f"нет тегов в {src}: {', '.join(sorted(missing))}")
    with open(dst, "wb") as f:
        f.write(out)
    print(f"{dst}: {', '.join(sorted(found))}, {len(out)} байт")


if __name__ == "__main__":
    main()
