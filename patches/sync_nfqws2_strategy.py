#!/usr/bin/env python3
"""Sync Padavan's NFQWS2 default strategy (strategy9) and referenced blobs
from upstream nfqws/nfqws2-keenetic etc/nfqws2/nfqws2.conf at an immutable commit.
"""

import argparse
import os
import re
import subprocess
import sys


BUILTIN_BLOBS = {
    "fake_default_tls",
    "fake_default_http",
    "fake_default_quic",
}


def extract_var(conf_text: str, name: str) -> str:
    pattern = re.compile(rf'^{re.escape(name)}="(.*?)"', re.MULTILINE | re.DOTALL)
    m = pattern.search(conf_text)
    if not m:
        raise ValueError(f'Could not find {name}="..." in nfqws2.conf')
    return m.group(1)


def parse_blob_map(base_args: str) -> dict[str, str]:
    blob_map: dict[str, str] = {}
    for m in re.finditer(r"--blob=([A-Za-z0-9_]+):@/opt/etc/nfqws2/blobs/([^\s\"']+)", base_args):
        blob_map[m.group(1)] = m.group(2)
    if not blob_map:
        raise ValueError("No --blob entries found in NFQWS_BASE_ARGS")
    return blob_map


def normalize_block(raw_block: str, hostlist_marker: str | None) -> list[str]:
    out: list[str] = []
    inserted_marker = hostlist_marker is None
    for raw_line in raw_block.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith("#"):
            out.append(line)
            continue

        # Split lines that combine multiple --filter-* flags onto separate lines.
        if line.startswith("--filter-") and " --filter-" in line:
            for part in line.split():
                out.append(part)
            continue

        if not inserted_marker and not line.startswith("--filter-"):
            out.append(hostlist_marker)  # type: ignore[arg-type]
            inserted_marker = True

        # Preserve single-quoting around < / > range flags (matches Padavan strategy9).
        if (line.startswith("--out-range=") or line.startswith("--in-range=")) and ("<" in line or ">" in line):
            if not (line.startswith("'") and line.endswith("'")):
                line = f"'{line}'"

        out.append(line)

    if not inserted_marker:
        raise ValueError(f"Failed to insert {hostlist_marker} into strategy block")
    return out


def find_referenced_blobs(lines: list[str]) -> list[str]:
    seen: list[str] = []
    for line in lines:
        if line.startswith("#"):
            continue
        for m in re.finditer(r"(?:^|:)(?:blob|seqovl_pattern)=([A-Za-z0-9_]+)", line):
            name = m.group(1)
            if name.startswith("0x") or name.startswith("0X") or name in BUILTIN_BLOBS:
                continue
            if name not in seen:
                seen.append(name)
    return seen


def download_blob(nfqws2_ref: str, filename: str, dest_path: str) -> int:
    url = f"https://raw.githubusercontent.com/nfqws/nfqws2-keenetic/{nfqws2_ref}/etc/nfqws2/blobs/{filename}"
    tmp_path = dest_path + ".tmp"
    if os.path.exists(tmp_path):
        os.remove(tmp_path)
    cmd = [
        "curl",
        "--fail",
        "--silent",
        "--show-error",
        "--location",
        "--retry", "5",
        "--retry-all-errors",
        "--retry-delay", "3",
        "--connect-timeout", "15",
        "--max-time", "120",
        "-o", tmp_path,
        url,
    ]
    subprocess.run(cmd, check=True)
    with open(tmp_path, "rb") as fh:
        data = fh.read()
    if len(data) == 0 or len(data) > 65536:
        raise ValueError(f"Blob {filename} has invalid size: {len(data)} bytes")
    head = data[:32].lower()
    if head.startswith(b"<!doctype") or head.startswith(b"<html") or head.startswith(b"404:"):
        raise ValueError(f"Blob {filename} appears to be an HTML/error response")
    os.replace(tmp_path, dest_path)
    return len(data)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--conf", required=True, help="Path to upstream etc/nfqws2/nfqws2.conf")
    ap.add_argument("--nfqws2-ref", required=True, help="40-char commit SHA of nfqws/nfqws2-keenetic")
    ap.add_argument("--nfqws2-version", default="", help="Optional version label for comments")
    ap.add_argument("--strategy-out", required=True, help="Destination path for strategy9")
    ap.add_argument("--blobs-dir", required=True, help="Destination directory for runtime blobs")
    args = ap.parse_args()

    if not re.fullmatch(r"[0-9a-f]{40}", args.nfqws2_ref):
        raise ValueError(f"Invalid --nfqws2-ref: {args.nfqws2_ref}")

    with open(args.conf, "r", encoding="utf-8") as fh:
        conf_text = fh.read()

    base_args = extract_var(conf_text, "NFQWS_BASE_ARGS")
    tcp_raw = extract_var(conf_text, "NFQWS_ARGS")
    quic_raw = extract_var(conf_text, "NFQWS_ARGS_QUIC")
    udp_raw = extract_var(conf_text, "NFQWS_ARGS_UDP")

    blob_map = parse_blob_map(base_args)

    tcp_lines = normalize_block(tcp_raw, "<HOSTLIST>")
    quic_lines = normalize_block(quic_raw, "<HOSTLIST_NOAUTO>")
    udp_lines = normalize_block(udp_raw, None)

    all_strategy_lines = tcp_lines + quic_lines + udp_lines
    referenced = find_referenced_blobs(all_strategy_lines)
    if not referenced:
        raise ValueError("No blobs referenced by upstream strategy")

    missing = [b for b in referenced if b not in blob_map]
    if missing:
        raise ValueError(f"Strategy references blobs missing from NFQWS_BASE_ARGS: {missing}")

    os.makedirs(args.blobs_dir, exist_ok=True)
    needed_files = {blob_map[name] for name in referenced}

    # Remove stale unused blobs so firmware flash stays lean.
    for existing in os.listdir(args.blobs_dir):
        if existing.endswith(".bin") and existing not in needed_files:
            os.remove(os.path.join(args.blobs_dir, existing))

    blob_decl_lines: list[str] = []
    for name in referenced:
        filename = blob_map[name]
        dest = os.path.join(args.blobs_dir, filename)
        size = download_blob(args.nfqws2_ref, filename, dest)
        print(f"Synced blob {name} -> {filename} ({size} bytes)")
        blob_decl_lines.append(f"--blob={name}:@/usr/share/zapret/blobs/{filename}")

    ver_label = f"v{args.nfqws2_version} ({args.nfqws2_ref[:12]})" if args.nfqws2_version else args.nfqws2_ref[:12]
    header = [
        f"### NFQWS2-keenetic default profile synced from {ver_label} for Padavan.",
        "### circular rotates strategies when repeated connection failures are detected.",
        "### Hostlist mode is selected in the native Padavan NFQWS2 page via <HOSTLIST>.",
        "### All Lua files are loaded by zapret.sh from /usr/share/zapret/lua.",
        "",
    ]

    output_lines = (
        header
        + blob_decl_lines
        + [
            "",
            "### TCP: HTTP handlers first, then circular TLS/MTProto strategy rotation.",
        ]
        + tcp_lines
        + [
            "",
            "### QUIC/UDP 443.",
            "--new",
        ]
        + quic_lines
        + [
            "",
            "### Other UDP applications.",
            "--new",
        ]
        + udp_lines
        + [""]
    )

    content = "\n".join(output_lines)

    # Sanity checks on generated strategy.
    for required in ("<HOSTLIST>", "<HOSTLIST_NOAUTO>", "--filter-tcp=", "--filter-udp=443", "--lua-desync=circular"):
        if required not in content:
            raise ValueError(f"Generated strategy9 missing required directive: {required}")

    os.makedirs(os.path.dirname(os.path.abspath(args.strategy_out)), exist_ok=True)
    with open(args.strategy_out, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(content)

    print(f"Wrote {args.strategy_out} ({len(output_lines)} lines, {len(referenced)} blobs)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
