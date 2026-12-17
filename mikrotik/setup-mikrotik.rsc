# SyncVPN RouterOS 7 Container Setup (idempotent)
# Prereqs: container package installed & /system/device-mode/update container=yes

/container/config set registry-url=https://ghcr.io tmpdir="usb1/syncvpn-tmp" ram-high=256.0MiB

# 1. Container bridge & veth
:if ([:len [/interface/bridge find name="syncvpn-br"]] = 0) do={ /interface/bridge add name=syncvpn-br comment="syncvpn" }
:if ([:len [/ip/address find interface="syncvpn-br"]] = 0) do={ /ip/address add address=172.17.20.1/24 interface=syncvpn-br comment="syncvpn" }
:if ([:len [/interface/veth find name="veth-syncvpn"]] = 0) do={ /interface/veth add name=veth-syncvpn address=172.17.20.2/24 gateway=172.17.20.1 comment="syncvpn" }
:if ([:len [/interface/bridge/port find interface="veth-syncvpn"]] = 0) do={ /interface/bridge/port add bridge=syncvpn-br interface=veth-syncvpn comment="syncvpn" }

# 2. Container environment & instance
/container/envs remove [find name="syncvpn-env"]
/container/envs add name=syncvpn-env key=SUB_URL value=""
/container/envs add name=syncvpn-env key=REF value=""
/container/envs add name=syncvpn-env key=MODE value="all"
/container/envs add name=syncvpn-env key=UI_PORT value="8710"
/container/envs add name=syncvpn-env key=VPN_MTU value="1400"
:if ([:len [/container find comment="syncvpn"]] = 0) do={
    /container add remote-image="ghcr.io/syncvpn/router-mikrotik:latest" interface=veth-syncvpn envlist=syncvpn-env root-dir="usb1/syncvpn-root" start-on-boot=yes logging=yes comment="syncvpn"
}

# 3. Routing table & gateway to container
:if ([:len [/routing/table find name="syncvpn"]] = 0) do={ /routing/table add name=syncvpn fib comment="syncvpn" }
/ip/route remove [find comment="syncvpn"]
/ip/route add dst-address=0.0.0.0/0 gateway=172.17.20.2 routing-table=syncvpn comment="syncvpn"

# 4. Bypass lists & client list
/ip/firewall/address-list remove [find comment="syncvpn"]
/ip/firewall/address-list add list=syncvpn_bypass address=0.0.0.0/8 comment="syncvpn"
/ip/firewall/address-list add list=syncvpn_bypass address=10.0.0.0/8 comment="syncvpn"
/ip/firewall/address-list add list=syncvpn_bypass address=100.64.0.0/10 comment="syncvpn"
/ip/firewall/address-list add list=syncvpn_bypass address=127.0.0.0/8 comment="syncvpn"
/ip/firewall/address-list add list=syncvpn_bypass address=169.254.0.0/16 comment="syncvpn"
/ip/firewall/address-list add list=syncvpn_bypass address=172.16.0.0/12 comment="syncvpn"
/ip/firewall/address-list add list=syncvpn_bypass address=192.168.0.0/16 comment="syncvpn"
/ip/firewall/address-list add list=syncvpn_bypass address=224.0.0.0/4 comment="syncvpn"
/ip/firewall/address-list add list=syncvpn_clients address=192.168.88.0/24 comment="syncvpn"

# 5. FastTrack fix (required so marked VPN connections are not bypassed)
/ip/firewall/filter set [find action=fasttrack-connection] connection-mark=no-mark

# 6. NAT for container egress & LAN-only web UI access on router IP
/ip/firewall/nat remove [find comment="syncvpn"]
/ip/firewall/nat add chain=srcnat src-address=172.17.20.0/24 out-interface-list=WAN action=masquerade comment="syncvpn"
/ip/firewall/nat add chain=dstnat in-interface-list=LAN dst-address=192.168.88.1 protocol=tcp dst-port=8710 action=dst-nat to-addresses=172.17.20.2 to-ports=8710 comment="syncvpn"

# 7. Policy-based routing & PPPoE/L2TP MSS clamping
/ip/firewall/mangle remove [find comment="syncvpn"]
/ip/firewall/mangle add chain=prerouting src-address-list=syncvpn_clients dst-address-list=!syncvpn_bypass connection-state=new action=mark-connection new-connection-mark=syncvpn_conn passthrough=yes comment="syncvpn"
/ip/firewall/mangle add chain=prerouting src-address-list=syncvpn_clients connection-mark=syncvpn_conn action=mark-routing new-routing-mark=syncvpn passthrough=no comment="syncvpn"
/ip/firewall/mangle add chain=forward connection-mark=syncvpn_conn protocol=tcp tcp-flags=syn action=change-mss new-mss=clamp-to-pmtu passthrough=yes comment="syncvpn"

# 8. Forward LAN DNS queries to container & block DoT (:853) leak
/ip/firewall/nat add chain=dstnat in-interface-list=LAN src-address-list=syncvpn_clients protocol=udp dst-port=53 action=dst-nat to-addresses=172.17.20.2 to-ports=53 comment="syncvpn"
/ip/firewall/nat add chain=dstnat in-interface-list=LAN src-address-list=syncvpn_clients protocol=tcp dst-port=53 action=dst-nat to-addresses=172.17.20.2 to-ports=53 comment="syncvpn"
/ip/firewall/filter remove [find comment="syncvpn-dot"]
/ip/firewall/filter add chain=forward src-address-list=syncvpn_clients protocol=tcp dst-port=853 action=reject reject-with=tcp-reset comment="syncvpn-dot"
/ip/firewall/filter add chain=forward src-address-list=syncvpn_clients protocol=udp dst-port=853 action=reject reject-with=icmp-port-unreachable comment="syncvpn-dot"

# Start container once pull completes: /container/start [find comment="syncvpn"]
# Web UI (LAN only): http://192.168.88.1:8710
