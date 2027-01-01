#!/usr/bin/env python3
"""Temporary two-host L3 lab. No customer forwarding, NAT, or default-route change."""
import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

# Dedicated non-production addresses and ports. Never reuse live TP27 names.
MODES = {
    "fou": ("tplabfou", "198.18.250.0/30", 37984, 1250),
    "awg": ("tplabawg", "198.18.250.4/30", 37985, 1250),
}
KEY_DIR = Path("/root/twinpanel-lab-keys")

def cmd(*args, check=True, timeout=10, **kwargs):
    return subprocess.run(args, check=check, timeout=timeout,
                          text=True, capture_output=True, **kwargs)

def exists(iface):
    return cmd("ip", "link", "show", "dev", iface, check=False).returncode == 0

def executable(name):
    for p in (shutil.which(name), "/usr/local/bin/" + name):
        if p and os.path.isfile(p) and os.access(p, os.X_OK):
            return p
    raise RuntimeError("missing executable: " + name)

def network_conflict(network, routes):
    for r in routes:
        dst = r.get("dst", "default")
        if dst == "default":
            continue
        try:
            n = ipaddress.ip_network(dst, strict=False)
        except ValueError:
            continue
        if n.version == 4 and network.overlaps(n):
            return dst
    return None

def parse_loss(output):
    m = re.search(r"([\d.]+)%\s*packet loss", output)
    return float(m.group(1)) if m else None

def public_key(value):
    import base64
    try:
        if len(base64.b64decode(value, validate=True)) != 32:
            raise ValueError()
    except Exception as exc:
        raise ValueError("invalid WireGuard public key") from exc
    return value

def make_key():
    awg = executable("awg")
    KEY_DIR.mkdir(mode=0o700, exist_ok=True)
    if KEY_DIR.is_symlink() or KEY_DIR.stat().st_mode & 0o077:
        raise RuntimeError("unsafe key directory")
    key = KEY_DIR / "awg.key"
    if key.is_symlink():
        raise RuntimeError("unsafe key path")
    if not key.exists():
        fd = os.open(key, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(cmd(awg, "genkey").stdout)
    if key.stat().st_mode & 0o077:
        raise RuntimeError("unsafe private-key permissions")
    print("PUBLIC_KEY=" + cmd(awg, "pubkey", input=key.read_text()).stdout.strip())

def probe(iface, peer, size):
    p = cmd("ping", "-n", "-I", iface, "-M", "do", "-s", str(size),
            "-c", "10", "-i", "0.4", "-W", "1", peer,
            check=False, timeout=12, env={**os.environ, "LC_ALL": "C"})
    loss = parse_loss(p.stdout)
    rtt = next((l for l in p.stdout.splitlines() if "min/avg/max" in l), "")
    print(json.dumps({"size": size, "loss_pct": loss, "rtt": rtt,
                      "rc": p.returncode}), flush=True)

def run_lab(a):
    iface, subnet, port, mtu = MODES[a.mode]
    network = ipaddress.ip_network(subnet)
    ips = list(network.hosts())
    local_ip, peer_ip = (ips[0], ips[1]) if a.role == "iran" else (ips[1], ips[0])
    local, remote = str(ipaddress.IPv4Address(a.local)), str(ipaddress.IPv4Address(a.remote))
    if local == remote:
        raise RuntimeError("same public IP")
    if exists(iface):
        raise RuntimeError("lab interface already exists; refusing to overwrite")
    routes = json.loads(cmd("ip", "-j", "-4", "route", "show", "table", "all").stdout)
    if conflict := network_conflict(network, routes):
        raise RuntimeError("lab address overlaps existing route: " + conflict)
    # Verify the local public IP really belongs to this host.
    addrs = json.loads(cmd("ip", "-j", "-4", "addr", "show").stdout)
    if not any(x.get("local") == local for i in addrs for x in i.get("addr_info", [])):
        raise RuntimeError("local public IP is not assigned")
    if cmd("ss", "-H", "-lun", "sport", "=", ":" + str(port)).stdout.strip():
        raise RuntimeError("UDP lab port already in use")
    if a.mode == "fou":
        # Load the standard kernel modules only; never unload shared modules.
        cmd("modprobe", "ip_gre", check=False)
        cmd("modprobe", "fou", check=False)
        if re.search(r"\bport\s+" + str(port) + r"\b", cmd("ip", "fou", "show").stdout):
            raise RuntimeError("FoU port already configured")
    else:
        awg = executable("awg")
        go = executable("amneziawg-go")
        key = KEY_DIR / "awg.key"
        if not key.is_file() or key.is_symlink() or key.stat().st_mode & 0o077:
            raise RuntimeError("run keygen on this host first")
        if not a.peer_key:
            raise RuntimeError("--peer-key is required for AWG")
        peer_key = public_key(a.peer_key)

    rules = []
    created_if = False
    created_fou = False
    comment = "TwinPanel-Isolated-Lab-" + a.mode

    def firewall(chain, *match):
        rule = [*match, "-m", "comment", "--comment", comment, "-j", "ACCEPT"]
        if cmd("iptables", "-w", "3", "-C", chain, *rule, check=False).returncode == 0:
            raise RuntimeError("preexisting lab firewall rule")
        cmd("iptables", "-w", "3", "-I", chain, "1", *rule)
        rules.append((chain, rule))

    try:
        if a.mode == "fou":
            cmd("ip", "fou", "add", "port", str(port), "ipproto", "47")
            created_fou = True
            cmd("ip", "link", "add", iface, "type", "gre", "local", local,
                "remote", remote, "ttl", "64", "key", "27037984",
                "encap", "fou", "encap-sport", "auto", "encap-dport", str(port), "encap-csum")
            created_if = True
        else:
            # No wg-quick, automatic routes or DNS. Keys stay on their own host.
            cmd(go, iface, timeout=15)
            created_if = True
            with tempfile.TemporaryDirectory(prefix="tplab-awg-") as directory:
                conf = Path(directory) / "peer.conf"
                conf.write_text("[Interface]\nPrivateKey = " + key.read_text().strip() +
                                "\nListenPort = " + str(port) +
                                "\nJc = 4\nJmin = 40\nJmax = 80\nS1 = 16\nS2 = 16\n"
                                "H1 = 121211\nH2 = 122211\nH3 = 123211\nH4 = 124211\n"
                                "[Peer]\nPublicKey = " + peer_key +
                                "\nAllowedIPs = " + str(peer_ip) + "/32\nEndpoint = " +
                                remote + ":" + str(port) + "\nPersistentKeepalive = 15\n")
                conf.chmod(0o600)
                # No secret config is printed, even if setconf fails.
                if cmd(awg, "setconf", iface, str(conf), check=False).returncode:
                    raise RuntimeError("AWG setconf rejected; verify installed tool version")
        firewall("INPUT", "-s", remote, "-d", local, "-p", "udp", "--dport", str(port))
        firewall("INPUT", "-i", iface, "-s", str(peer_ip), "-d", str(local_ip), "-p", "icmp")
        cmd("ip", "addr", "add", str(local_ip) + "/" + str(network.prefixlen), "dev", iface)
        cmd("ip", "link", "set", "dev", iface, "mtu", str(mtu), "up")
        print(f"LAB_READY mode={a.mode} role={a.role} iface={iface} peer={peer_ip} port={port}", flush=True)
        deadline = time.monotonic() + a.seconds
        while time.monotonic() + 24 <= deadline:
            for size in (56, 1100):
                probe(iface, str(peer_ip), size)
            time.sleep(2)
        print("LAB_FINISHED", flush=True)
    finally:
        if created_if:
            cmd("ip", "link", "del", iface, check=False)
        if created_fou:
            cmd("ip", "fou", "del", "port", str(port), check=False)
        for chain, rule in reversed(rules):
            cmd("iptables", "-w", "3", "-D", chain, *rule, check=False)
        print("LAB_CLEANUP_ATTEMPTED", flush=True)

def main():
    os.umask(0o077)
    if os.geteuid() != 0:
        raise RuntimeError("run as root")
    p = argparse.ArgumentParser(description=__doc__)
    sp = p.add_subparsers(dest="action", required=True)
    sp.add_parser("keygen")
    r = sp.add_parser("run")
    r.add_argument("--mode", choices=MODES, required=True)
    r.add_argument("--role", choices=("iran", "exit"), required=True)
    r.add_argument("--local", required=True)
    r.add_argument("--remote", required=True)
    r.add_argument("--peer-key")
    r.add_argument("--seconds", type=int, default=180, choices=range(60,301), metavar="60..300")
    a = p.parse_args()
    def stop(*_):
        raise KeyboardInterrupt()
    for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        signal.signal(sig, stop)
    try:
        if a.action == "keygen":
            make_key()
        else:
            run_lab(a)
    except KeyboardInterrupt:
        print("LAB_INTERRUPTED", flush=True)
    except Exception as exc:
        # subprocess exception text can include a command line; never show it.
        print("LAB_ERROR:", str(exc) if isinstance(exc, (RuntimeError, ValueError)) else type(exc).__name__, file=sys.stderr)
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
