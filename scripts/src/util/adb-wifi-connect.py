#! /usr/bin/env nix-shell
#! nix-shell --pure -i python3 -p "python3.withPackages(p: [p.qrcode])" android-tools iproute2
# --pure is required: otherwise, when started from another nix-shell, that
# shell's exported shellHook runs here too and can put e.g. a venv's python
# first in PATH.
"""
adb-wifi-connect [PAIRING_CODE]

Discover Android devices with Wireless debugging enabled on the local network
and `adb connect` to them. If none can be connected because they are not
paired yet, show a QR code to scan from
  Developer options > Wireless debugging > Pair device with QR code
and pair automatically. If PAIRING_CODE is given, "Pair device with pairing
code" is used instead.

Discovery sends mDNS queries both to the multicast group and unicast to every
host of each LAN subnet (some routers don't forward multicast between wired
and Wi-Fi). If another interface (e.g. a VPN) routes the device's IP, a /32
host route via the LAN interface is added with sudo.
"""
import ipaddress
import random
import select
import shutil
import socket
import string
import struct
import subprocess
import sys
import time

import qrcode

CONNECT_SVC = "_adb-tls-connect._tcp.local"
PAIRING_SVC = "_adb-tls-pairing._tcp.local"
MDNS = ("224.0.0.251", 5353)
SKIP_IFACES = ("lo", "docker", "br-", "veth", "virbr", "vnet", "tun", "tap", "wg")
BROWSE_SECS = 3
PAIR_TIMEOUT = 180
# sudo is setuid, so it has to come from the system rather than from nixpkgs.
SUDO = shutil.which("sudo", path="/run/wrappers/bin:/usr/bin:/bin")


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def run(*cmd, timeout=20):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return (r.stdout + r.stderr).strip()
    except subprocess.TimeoutExpired:
        return "timeout"


def adb(*args, timeout=20):
    return run("adb", *args, timeout=timeout)


# --------------------------------------------------------------------------
# Minimal DNS wire format (only what mDNS browsing needs)
# --------------------------------------------------------------------------

T_PTR, T_SRV = 12, 33


def dns_query(name, qtype, qclass):
    labels = b"".join(bytes([len(p)]) + p.encode() for p in name.split(".") if p)
    return struct.pack(">6H", 0, 0, 1, 0, 0, 0) + labels + b"\0" + struct.pack(">HH", qtype, qclass)


def _read_name(data, off):
    labels, end = [], None
    for _ in range(128):  # guard against compression loops
        n = data[off]
        if n & 0xC0 == 0xC0:
            if end is None:
                end = off + 2
            off = ((n & 0x3F) << 8) | data[off + 1]
        elif n == 0:
            return ".".join(labels), (end if end is not None else off + 1)
        else:
            labels.append(data[off + 1 : off + 1 + n].decode())
            off += 1 + n
    raise IndexError("name too long")


def dns_records(data):
    """[(name, type, value)] from all record sections; value is the PTR
    target name, the SRV port, or None."""
    _, _, qd, an, ns, ar = struct.unpack_from(">6H", data)
    off = 12
    for _ in range(qd):
        _, off = _read_name(data, off)
        off += 4
    out = []
    for _ in range(an + ns + ar):
        name, off = _read_name(data, off)
        rtype, _, _, rdlen = struct.unpack_from(">HHIH", data, off)
        off += 10
        value = None
        if rtype == T_PTR:
            value, _ = _read_name(data, off)
        elif rtype == T_SRV:
            value = struct.unpack_from(">H", data, off + 4)[0]
        out.append((name, rtype, value))
        off += rdlen
    return out


# --------------------------------------------------------------------------
# Discovery
# --------------------------------------------------------------------------

def lan_interfaces():
    """[(ifname, IPv4Interface)] for physical-ish broadcast LAN interfaces."""
    out = []
    for line in run("ip", "-4", "-o", "addr", "show", "scope", "global").splitlines():
        f = line.split()
        ifname, cidr = f[1], f[3]
        if "brd" not in f or ifname.startswith(SKIP_IFACES):
            continue
        out.append((ifname, ipaddress.IPv4Interface(cidr)))
    return out


class Browser:
    def __init__(self):
        self.socks = {}  # query sockets: sock -> (ifname, unicast hosts)
        self.ifaces = lan_interfaces()
        # Devices may answer by multicast instead of unicast to our port, so
        # also listen on 5353 (shared with other mDNS users via SO_REUSEPORT).
        self.listener = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
        self.listener.bind(("", MDNS[1]))
        self.listener.setblocking(False)
        for ifname, iface in self.ifaces:
            try:
                self.listener.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP,
                                         socket.inet_aton(MDNS[0]) + iface.ip.packed)
            except OSError:
                pass
        self.old_socks = {}
        if not self.ifaces:
            log("no LAN interfaces found")

    def _new_socks(self):
        socks = {}
        for ifname, iface in self.ifaces:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, ifname.encode())
            s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, iface.ip.packed)
            s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
            s.bind((str(iface.ip), 0))  # non-5353 port => legacy unicast replies
            s.setblocking(False)
            hosts = []
            if iface.network.prefixlen >= 22:
                hosts = [str(h) for h in iface.network.hosts() if h != iface.ip]
            socks[s] = (ifname, hosts)
        return socks

    def close(self):
        self.listener.close()
        for s in [*self.socks, *self.old_socks]:
            s.close()

    def iface_for(self, ip):
        addr = ipaddress.IPv4Address(ip)
        for ifname, iface in self.ifaces:
            if addr in iface.network:
                return ifname
        return None

    def query(self, svc):
        # mDNS: id 0, no RD; class IN with the QU bit (0x8000) so responders
        # reply by unicast (multicast Wi-Fi -> wired is unreliable).
        wire = dns_query(svc, T_PTR, 0x8001)
        # Packets to absent hosts sit in the socket's send buffer until ARP
        # gives up, which would block further sends: use fresh sockets per
        # round, keeping the previous round's open for late replies.
        for s in self.old_socks:
            s.close()
        self.old_socks, self.socks = self.socks, self._new_socks()
        for s, (_, hosts) in self.socks.items():
            for dst in [MDNS[0], *hosts]:
                try:
                    s.sendto(wire, (dst, MDNS[1]))
                except OSError:
                    pass

    def browse(self, svc, secs=BROWSE_SECS, until=None):
        """Return {instance: (ip, port, ifname)} for `svc`."""
        found = {}
        end = time.monotonic() + secs
        next_query = 0
        while time.monotonic() < end:
            now = time.monotonic()
            if now >= next_query:
                self.query(svc)
                next_query = now + 1.0
            r, _, _ = select.select([self.listener, *self.socks, *self.old_socks], [], [], 0.2)
            for s in r:
                while True:
                    try:
                        data, (src, _) = s.recvfrom(9000)
                    except BlockingIOError:
                        break
                    ifname = self.iface_for(src)
                    if ifname:
                        self._parse(data, src, svc, ifname, found)
            if until and until(found):
                break
        return found

    @staticmethod
    def _parse(data, src, svc, ifname, found):
        try:
            records = dns_records(data)
        except (IndexError, struct.error, UnicodeDecodeError):
            return
        svc = svc.rstrip(".").lower()
        ptrs, srvs = [], {}
        for name, rtype, value in records:
            if rtype == T_PTR and name.lower() == svc:
                ptrs.append(value)
            elif rtype == T_SRV:
                srvs[name.lower()] = value
        for name in ptrs:
            port = srvs.get(name.lower())
            if port and name.lower().endswith("." + svc):
                found[name[: -len(svc) - 1]] = (src, port, ifname)


# --------------------------------------------------------------------------
# adb helpers
# --------------------------------------------------------------------------

def ensure_route(ip, ifname):
    out = run("ip", "route", "get", ip)
    dev = out.split(" dev ", 1)[1].split()[0] if " dev " in out else None
    if dev == ifname:
        return
    log(f"{ip} is routed via {dev}, adding host route via {ifname}")
    if not SUDO:
        log("sudo not found, can't add the route")
        return
    out = run(SUDO, "-n", "ip", "route", "replace", f"{ip}/32", "dev", ifname)
    if out:
        log(out)


def device_state(serial):
    return adb("-s", serial, "get-state", timeout=5)


def try_connect(services):
    connected = []
    for instance, (ip, port, ifname) in services.items():
        addr = f"{ip}:{port}"
        if device_state(addr) == "device":
            log(f"already connected: {addr} ({instance})")
            connected.append(addr)
            continue
        ensure_route(ip, ifname)
        out = adb("connect", addr)
        time.sleep(0.5)
        if device_state(addr) == "device":
            log(f"connected: {addr} ({instance})")
            connected.append(addr)
        else:
            log(f"could not connect to {addr} ({instance}): {out}")
            adb("disconnect", addr, timeout=5)
    return connected


def print_qr(data):
    qr = qrcode.QRCode(border=2)
    qr.add_data(data)
    qr.make(fit=True)
    qr.print_ascii(out=sys.stderr, invert=True)


def pair(br, code=None):
    if code:
        log("Waiting for a device in 'Pair device with pairing code' mode...")
        want = lambda inst: True
        password = code
    else:
        name = "adb-wifi-connect-" + "".join(random.choices(string.ascii_lowercase + string.digits, k=6))
        password = "".join(random.choices(string.ascii_letters + string.digits, k=12))
        log("Device not paired. On the phone open:")
        log("  Developer options > Wireless debugging > Pair device with QR code")
        log("and scan this:\n")
        print_qr(f"WIFI:T:ADB;S:{name};P:{password};;")
        want = lambda inst: inst == name

    found = br.browse(PAIRING_SVC, secs=PAIR_TIMEOUT, until=lambda f: any(map(want, f)))
    targets = [(i, v) for i, v in found.items() if want(i)]
    if not targets:
        log("timed out waiting for pairing service")
        return None
    _, (ip, port, ifname) = targets[0]
    ensure_route(ip, ifname)
    log(f"pairing with {ip}:{port}...")
    out = adb("pair", f"{ip}:{port}", password, timeout=30)
    log(out)
    return ip if "Successfully paired" in out else None


def main():
    code = sys.argv[1] if len(sys.argv) > 1 else None
    if code in ("-h", "--help"):
        print(__doc__.strip())
        return 0

    adb("start-server")
    br = Browser()
    try:
        if not code:
            services = br.browse(CONNECT_SVC)
            if not services:
                log("no wireless adb devices found")
            elif try_connect(services):
                return 0

        ip = pair(br, code)
        if not ip:
            return 1

        # The device (re)advertises its connect service once paired.
        for _ in range(5):
            services = {i: v for i, v in br.browse(CONNECT_SVC).items() if v[0] == ip}
            if services and try_connect(services):
                return 0
        log("paired, but failed to connect")
        return 1
    finally:
        br.close()


if __name__ == "__main__":
    sys.exit(main())
