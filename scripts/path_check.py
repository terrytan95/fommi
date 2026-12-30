#!/usr/bin/env python3
"""Read local route evidence for one numeric endpoint. No connections or configuration writes."""
import argparse
import ipaddress
import json
import platform
import re
import shutil
import subprocess


def read(args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=6, check=True)
    return result.stdout


def local_path(target):
    if platform.system() == "Darwin":
        family = "-inet6" if target.version == 6 else "-inet"
        table = read(["/sbin/route", "-n", "get", family, str(target)])
        result = re.search(r"^\s*interface:\s+([a-zA-Z0-9_.-]+)$", table, re.M)
        if not result:
            return [], False
        name = result.group(1)
        data = read(["/sbin/ifconfig", name])
        locals_ = re.findall(r"^\s*inet6?\s+([0-9a-fA-F:.]+)", data, re.M)
        flags = re.search(r"flags:\s*<([^>]+)>", table)
        on_link = (name.startswith(("en", "bridge")) and flags is not None
                   and "GATEWAY" not in flags.group(1))
        return locals_, on_link
    if platform.system() == "Windows":
        # Only the normalized IP literal is substituted. The report contains no names or addresses.
        command = ("$ErrorActionPreference='Stop'; "
                   "$r=Find-NetRoute -RemoteIPAddress '" + str(target) + "'; "
                   "$r | ForEach-Object { if ($_.IPAddress) {$_.IPAddress} }")
        data = read(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", command])
        return data.splitlines(), False
    return [], False


def classify(target, sources, on_link, status):
    if target.is_loopback:
        return "loopback"
    addresses = {ipaddress.ip_address(value) for value in sources}
    if target in addresses:
        return "self"
    own = {ipaddress.ip_address(value) for value in
           (status.get("TailscaleIPs") or (status.get("Self") or {}).get("TailscaleIPs") or [])}
    if not own.intersection(addresses):
        return "on-link interface" if on_link else "unknown"
    if status.get("BackendState") != "Running":
        return "unknown"
    peers = (status.get("Peer") or {}).values()
    for peer in peers:
        if target in {ipaddress.ip_address(value) for value in peer.get("TailscaleIPs") or []}:
            return "Tailscale peer address"
    for peer in peers:
        for item in peer.get("PrimaryRoutes") or []:
            prefix = ipaddress.ip_network(item, strict=False)
            if prefix.prefixlen > 0 and target in prefix:
                return "Tailscale subnet route"
    return "unknown"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("address", type=ipaddress.ip_address, help="one IPv4 or IPv6 address")
    args = parser.parse_args()
    if getattr(args.address, "scope_id", None) or args.address.is_unspecified or args.address.is_multicast:
        parser.error("Use one unicast address without a zone suffix.")
    result = "unknown"
    try:
        sources, on_link = local_path(args.address)
        status = {}
        cli = shutil.which("tailscale")
        if cli and not args.address.is_loopback:
            try:
                status = json.loads(read([cli, "status", "--json"]))
            except (OSError, ValueError, subprocess.SubprocessError):
                pass
        result = classify(args.address, sources, on_link, status)
    except (OSError, ValueError, TypeError, AttributeError, subprocess.SubprocessError):
        pass
    print(json.dumps({"localRouteEvidence": result, "peerReachability": "not tested",
                      "sessionApproval": "not tested", "directOrRelayed": "not tested"}))
    return 2 if result == "unknown" else 0


if __name__ == "__main__":
    raise SystemExit(main())
