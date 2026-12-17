#!/usr/bin/env python3
"""Assemble router/src/*.sh into router/syncvpn.sh and optionally build standalone/LuCI UI."""
import json
import pathlib
import shutil
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
SRC = HERE / "src"
OUT = HERE / "syncvpn.sh"


def assemble(check_only=False):
    parts = sorted(p for p in SRC.glob("*.sh") if p.is_file())
    if not parts:
        sys.exit("router/src/*.sh not found")
    chunks = ["#!/bin/sh\n"]
    for p in parts:
        raw = p.read_bytes()
        if b"\r" in raw:
            sys.exit(f"CRLF in {p.name}")
        text = raw.decode("utf-8")
        if text.startswith("#!/bin/sh\n"):
            text = text[len("#!/bin/sh\n"):]
        text = text.strip("\n")
        if text:
            chunks.append(text + "\n")
    built = "\n".join(chunks)
    if check_only:
        cur = OUT.read_text(encoding="utf-8") if OUT.exists() else ""
        if cur != built:
            sys.exit("router/syncvpn.sh is out of date; run: python router/build.py")
        return OUT
    OUT.write_bytes(built.encode("utf-8"))
    sh = next((p for p in ("/bin/sh", r"C:\Program Files\Git\bin\sh.exe") if pathlib.Path(p).exists()), shutil.which("sh"))
    if sh:
        r = subprocess.run([sh, "-n", str(OUT)], capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"sh -n failed:\n{r.stderr}")
    return OUT


def build_ui(out_dir):
    out = pathlib.Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    ui = HERE / "ui"
    css = (ui / "app.css").read_text(encoding="utf-8")
    js = (ui / "app.js").read_text(encoding="utf-8")
    if "</script" in js or "</style" in css:
        sys.exit("ui/app.* contains </script> or </style>")
    standalone = (ui / "keenetic.html").read_text(encoding="utf-8").replace("/*APP_CSS*/", css).replace("/*APP_JS*/", js)
    built = {
        "keenetic-ui.html": standalone,
        "router-ui.html": standalone,
        "luci-syncvpn.js": (ui / "luci.js").read_text(encoding="utf-8")
            .replace('/*APP_CSS_JSON*/""', json.dumps(css, ensure_ascii=False)).replace("/*APP_JS*/", js),
        "luci-menu.json": (ui / "luci-menu.json").read_text(encoding="utf-8"),
        "luci-acl.json": (ui / "luci-acl.json").read_text(encoding="utf-8"),
    }
    for name, text in built.items():
        if "\r" in text:
            sys.exit(f"{name}: CRLF in ui/")
        if "/*APP_" in text:
            sys.exit(f"{name}: placeholder not replaced")
        (out / name).write_text(text, encoding="utf-8", newline="\n")
    return out


def main():
    if "--ui" in sys.argv:
        idx = sys.argv.index("--ui")
        if idx + 1 >= len(sys.argv):
            sys.exit("usage: build.py --ui <dir>")
        d = build_ui(sys.argv[idx + 1])
        print(f"built UI in {d}")
        return
    check = "--check" in sys.argv
    out = assemble(check_only=check)
    if check:
        print(f"ok: {out}")
    else:
        print(f"built {out} ({out.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
