#!/usr/bin/env python3
"""Generate an idempotent MikroTik RouterOS 7 setup or uninstall .rsc script."""
import argparse
import ipaddress
from itertools import islice
import re
import sys


def check_safe(name: str, value: str, pattern: str | None = None) -> str:
    if any(ord(c) < 32 or ord(c) == 127 for c in value):
        sys.exit(f"invalid control characters in --{name}")
    if pattern and not re.fullmatch(pattern, value):
        sys.exit(f"invalid --{name}: {value!r}")
    return value


def escape_ros(value: str) -> str:
    check_safe("value", value)
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("[", "\\[")


def render_setup(args) -> str:
    net = ipaddress.IPv4Network(args.container_subnet, strict=False)
    hosts = list(islice(net.hosts(), 2))
    if len(hosts) < 2:
        sys.exit("container-subnet must have at least 2 host addresses")
    gw_ip = str(hosts[0])
    ctr_ip = str(hosts[1])
    prefix = net.prefixlen

    router_ip = str(ipaddress.IPv4Address(args.router_ip))
    lan_net = ipaddress.IPv4Network(args.lan_subnet, strict=False)
    if net.overlaps(lan_net) or ipaddress.IPv4Address(router_ip) not in lan_net:
        sys.exit("router-ip must belong to lan-subnet, separate from container-subnet")
    disk = check_safe("disk", args.disk.strip("/"), r"[A-Za-z0-9_-][A-Za-z0-9._-]*")
    ref = escape_ros(check_safe("ref", args.ref or "", r"(?:[A-Za-z0-9_-]{3,64})?"))
    sub_url = escape_ros(args.sub_url or "")
    mode = escape_ros(args.mode)
    image = check_safe("image", args.image.removeprefix("ghcr.io/"), r"[A-Za-z0-9._-]+/[A-Za-z0-9._:/-]+") if args.image else ""
    source = f'remote-image="{image}"' if image else f'file="{disk}/syncvpn.tar"'
    if args.ui_port in {53, 10870, 10871, 10872, 10873} or 10901 <= args.ui_port <= 10999:
        sys.exit("ui-port conflicts with a container service")
    if not (1 <= args.ui_port <= 65535):
        sys.exit("invalid --ui-port")
    if not (576 <= args.mtu <= 1500):
        sys.exit("invalid --mtu")

    env_key = "list" if args.ros_720 else "name"
    env_ref = "envlists" if args.ros_720 else "envlist"

    lines = [
        "# SyncVPN RouterOS 7 Container Setup (idempotent)",
        "# Prereqs: container package installed & /system/device-mode/update container=yes",
        "",
        "# Select the image registry in /container/config before importing." if image else f"# Upload the archive for your CPU to {disk}/syncvpn.tar before importing.",
        "",
        "# 1. Container bridge & veth",
        ':if ([:len [/interface/bridge find name="syncvpn-br"]] = 0) do={ /interface/bridge add name=syncvpn-br comment="syncvpn" }',
        f':if ([:len [/ip/address find interface="syncvpn-br"]] = 0) do={{ /ip/address add address={gw_ip}/{prefix} interface=syncvpn-br comment="syncvpn" }}',
        f':if ([:len [/interface/veth find name="veth-syncvpn"]] = 0) do={{ /interface/veth add name=veth-syncvpn address={ctr_ip}/{prefix} gateway={gw_ip} comment="syncvpn" }}',
        ':if ([:len [/interface/bridge/port find interface="veth-syncvpn"]] = 0) do={ /interface/bridge/port add bridge=syncvpn-br interface=veth-syncvpn comment="syncvpn" }',
        "",
        "# 2. Container environment & instance",
        f'/container/envs remove [find {env_key}="syncvpn-env"]',
        f'/container/envs add {env_key}=syncvpn-env key=SUB_URL value="{sub_url}"',
        f'/container/envs add {env_key}=syncvpn-env key=REF value="{ref}"',
        f'/container/envs add {env_key}=syncvpn-env key=MODE value="{mode}"',
        f'/container/envs add {env_key}=syncvpn-env key=UI_PORT value="{args.ui_port}"',
        f'/container/envs add {env_key}=syncvpn-env key=VPN_MTU value="{args.mtu}"',
        ':if ([:len [/container find comment="syncvpn"]] = 0) do={',
        f'    /container add {source} interface=veth-syncvpn {env_ref}=syncvpn-env root-dir="{disk}/syncvpn-root" start-on-boot=yes logging=yes comment="syncvpn"',
        "}",
        "",
        "# 3. Routing table & gateway to container",
        ':if ([:len [/routing/table find name="syncvpn"]] = 0) do={ /routing/table add name=syncvpn fib comment="syncvpn" }',
        '/ip/route remove [find comment="syncvpn"]',
        f'/ip/route add dst-address=0.0.0.0/0 gateway={ctr_ip} routing-table=syncvpn comment="syncvpn"',
        "",
        "# 4. Bypass lists & client list",
        '/ip/firewall/address-list remove [find list="syncvpn_bypass" comment="syncvpn"]',
        '/ip/firewall/address-list add list=syncvpn_bypass address=0.0.0.0/8 comment="syncvpn"',
        '/ip/firewall/address-list add list=syncvpn_bypass address=10.0.0.0/8 comment="syncvpn"',
        '/ip/firewall/address-list add list=syncvpn_bypass address=100.64.0.0/10 comment="syncvpn"',
        '/ip/firewall/address-list add list=syncvpn_bypass address=127.0.0.0/8 comment="syncvpn"',
        '/ip/firewall/address-list add list=syncvpn_bypass address=169.254.0.0/16 comment="syncvpn"',
        '/ip/firewall/address-list add list=syncvpn_bypass address=172.16.0.0/12 comment="syncvpn"',
        '/ip/firewall/address-list add list=syncvpn_bypass address=192.168.0.0/16 comment="syncvpn"',
        '/ip/firewall/address-list add list=syncvpn_bypass address=224.0.0.0/4 comment="syncvpn"',
        f':if ([:len [/ip/firewall/address-list find list="syncvpn_clients"]] = 0) do={{ /ip/firewall/address-list add list=syncvpn_clients address={lan_net} disabled=yes comment="syncvpn" }}',
        "",
        "# 5. Before enabling clients, restrict FastTrack to connection-mark=no-mark.",
        "# Existing FastTrack rules are never overwritten by this import.",
        "",
        "# 6. NAT for container egress & LAN-only web UI access on router IP",
        '/ip/firewall/nat remove [find comment="syncvpn"]',
        f'/ip/firewall/nat add chain=srcnat src-address={net} out-interface-list=WAN action=masquerade comment="syncvpn"',
        f'/ip/firewall/nat add chain=dstnat in-interface-list=LAN dst-address={router_ip} protocol=tcp dst-port={args.ui_port} action=dst-nat to-addresses={ctr_ip} to-ports={args.ui_port} comment="syncvpn"',
        "",
        "# 7. Policy-based routing & PPPoE/L2TP MSS clamping",
        '/ip/firewall/mangle remove [find comment="syncvpn"]',
        '/ip/firewall/mangle add chain=prerouting in-interface-list=LAN src-address-list=syncvpn_clients dst-address-type=!local dst-address-list=!syncvpn_bypass connection-state=new connection-mark=no-mark action=mark-connection new-connection-mark=syncvpn_conn passthrough=yes comment="syncvpn"',
        '/ip/firewall/mangle add chain=prerouting src-address-list=syncvpn_clients connection-mark=syncvpn_conn action=mark-routing new-routing-mark=syncvpn passthrough=no comment="syncvpn"',
        '/ip/firewall/mangle add chain=forward connection-mark=syncvpn_conn protocol=tcp tcp-flags=syn action=change-mss new-mss=clamp-to-pmtu passthrough=yes comment="syncvpn"',
    ]

    lines.append('/ip/firewall/filter remove [find comment="syncvpn-dot"]')
    if args.dns_proxy:
        lines += [
            "",
            "# 8. Forward LAN DNS queries to container & block DoT (:853) leak",
            f'/ip/firewall/nat add chain=dstnat in-interface-list=LAN src-address-list=syncvpn_clients protocol=udp dst-port=53 action=dst-nat to-addresses={ctr_ip} to-ports=53 comment="syncvpn"',
            f'/ip/firewall/nat add chain=dstnat in-interface-list=LAN src-address-list=syncvpn_clients protocol=tcp dst-port=53 action=dst-nat to-addresses={ctr_ip} to-ports=53 comment="syncvpn"',
            '/ip/firewall/filter add chain=forward src-address-list=syncvpn_clients protocol=tcp dst-port=853 action=reject reject-with=tcp-reset comment="syncvpn-dot"',
            '/ip/firewall/filter add chain=forward src-address-list=syncvpn_clients protocol=udp dst-port=853 action=reject reject-with=icmp-port-unreachable comment="syncvpn-dot"',
        ]

    lines += [
        "",
        "# Start container once pull completes: /container/start [find comment=\"syncvpn\"]",
        '# After checking VPN and FastTrack: /ip/firewall/address-list enable [find list="syncvpn_clients" comment="syncvpn"]',
        f"# Web UI (LAN only): http://{router_ip}:{args.ui_port}",
        "",
    ]
    return "\n".join(lines)


def render_uninstall(ros_720=False) -> str:
    env_key = "list" if ros_720 else "name"
    return "\n".join([
        "# SyncVPN RouterOS 7 Uninstall",
        '/ip/firewall/mangle remove [find comment="syncvpn"]',
        '/ip/firewall/nat remove [find comment="syncvpn"]',
        '/ip/firewall/filter remove [find comment="syncvpn-dot"]',
        '/container/stop [find comment="syncvpn"]',
        ':delay 3s',
        '/container/remove [find comment="syncvpn"]',
        f'/container/envs remove [find {env_key}="syncvpn-env"]',
        '/ip/firewall/address-list remove [find comment="syncvpn"]',
        '/ip/route remove [find comment="syncvpn"]',
        '/routing/table remove [find name="syncvpn" comment="syncvpn"]',
        '/interface/bridge/port remove [find comment="syncvpn"]',
        '/interface/veth remove [find name="veth-syncvpn" comment="syncvpn"]',
        '/ip/address remove [find comment="syncvpn"]',
        '/interface/bridge remove [find name="syncvpn-br" comment="syncvpn"]',
        "",
    ])


def main():
    p = argparse.ArgumentParser(description="Generate MikroTik RouterOS 7 .rsc script")
    p.add_argument("--sub-url", default="", help="Subscription URL or proxy URI (leave empty for web onboarding)")
    p.add_argument("--ref", default="", help="Partner/master referral code")
    p.add_argument("--mode", default="all", choices=["all", "full", "list"])
    p.add_argument("--disk", default="usb1", help="USB/NVMe disk name on MikroTik")
    p.add_argument("--lan-subnet", default="192.168.88.0/24")
    p.add_argument("--router-ip", default="192.168.88.1")
    p.add_argument("--container-subnet", default="172.17.20.0/24")
    p.add_argument("--image", default="", help="Optional remote image in the configured registry. Default: <disk>/syncvpn.tar")
    p.add_argument("--ui-port", type=int, default=8710)
    p.add_argument("--mtu", type=int, default=1400)
    p.add_argument("--dns-proxy", action="store_true", help="Redirect LAN port 53 DNS into container & block DoT")
    p.add_argument("--ros-720", action="store_true", help="Use RouterOS 7.20+ container env syntax (list/envlists)")
    p.add_argument("--uninstall", action="store_true", help="Print uninstall .rsc instead")
    p.add_argument("-o", "--out", default="", help="Write output to file")
    args = p.parse_args()

    out = render_uninstall(args.ros_720) if args.uninstall else render_setup(args)
    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            f.write(out)
    else:
        sys.stdout.write(out)


if __name__ == "__main__":
    main()
