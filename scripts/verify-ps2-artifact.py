#!/usr/bin/env python3
"""Verify the complete iOS arm64 PS2 artifact package before GitHub upload."""
from pathlib import Path
import hashlib
import subprocess
import sys

root = Path(sys.argv[1] if len(sys.argv) > 1 else "build/ps2-nojit").resolve()
required = [
    root / "libPCSX2.a",
    root / "libPOCKETSTATION_PS2_HOST_ADAPTER.a",
    root / "include/PS2Bridge.h",
    root / "include/PS2IOSMetalHost.h",
    root / "PS2-HOST-SYMBOL-AUDIT.txt",
    root / "PS2-ADAPTER-EXPORTED-SYMBOLS.txt",
    root / "PS2-PUBLIC-ABI-SYMBOLS.txt",
    root / "STATIC-LIBRARIES.txt",
    root / "SHA256SUMS.txt",
    root / "PS2-CORE-REPORT.txt",
    root / "POCKETSTATION-HOST-ADAPTER-REPORT.txt",
    root / "PS2-LINK-SMOKE-REPORT.txt",
    root / "PS2-LINK-DEPENDENCIES.txt",
    root / "PS2-LINK-SYSTEM-FLAGS.txt",
    root / "PS2-LINK-COMMAND-AUDIT.txt",
    root / "resources/GameIndex.yaml",
    root / "resources/patches.zip",
    root / "resources/game_controller_db.txt",
    root / "resources/cover-placeholder.png",
]
missing = [str(path.relative_to(root)) for path in required if not path.is_file() or path.stat().st_size == 0]
if missing:
    raise SystemExit("PS2 artifact package is incomplete: " + ", ".join(missing))

symbols = set()
for line in (root / "PS2-ADAPTER-EXPORTED-SYMBOLS.txt").read_text(errors="replace").splitlines():
    fields = line.split()
    if fields:
        symbols.add(fields[-1].lstrip("_"))
expected = {
    "ps2_host_initialize_platform", "ps2_host_pump_events",
    "ps2_host_touch_button", "ps2_host_touch_axis", "ps2_host_shutdown_platform",
}
missing_symbols = sorted(expected - symbols)
if missing_symbols:
    raise SystemExit("PS2 adapter is missing exported symbols: " + ", ".join(missing_symbols))

manifest = (root / "PS2-PUBLIC-ABI-SYMBOLS.txt").read_text().splitlines()
public_abi = {
    "ps2_host_initialize_platform", "ps2_host_pump_events", "ps2_host_touch_button",
    "ps2_host_touch_axis", "ps2_host_shutdown_platform", "ps2_host_initialize",
    "ps2_host_prepare_runtime", "ps2_host_select_bios", "ps2_host_start_game",
    "ps2_host_request_stop", "ps2_host_join", "ps2_host_state",
    "ps2_host_set_callbacks", "ps2_host_clear_callbacks",
}
if set(manifest) != public_abi:
    raise SystemExit("Public ABI manifest does not match the required C bridge functions")

libraries = [line.split("\t", 1)[0] for line in (root / "STATIC-LIBRARIES.txt").read_text().splitlines() if line.strip()]
if "libPCSX2.a" not in libraries:
    raise SystemExit("Static library manifest does not include libPCSX2.a")
for name in libraries:
    candidate = root / "lib" / name
    if name == "libPCSX2.a":
        candidate = root / name
    if not candidate.is_file() or candidate.stat().st_size == 0:
        raise SystemExit(f"Static dependency is missing from package: {name}")
    subprocess.run(["lipo", str(candidate), "-verify_arch", "arm64"], check=True)

subprocess.run(["lipo", str(root / "libPOCKETSTATION_PS2_HOST_ADAPTER.a"), "-verify_arch", "arm64"], check=True)

# The app must reuse the exact archive order extracted from the successful
# final-link command; a sorted filename inventory is not a valid link order.
link_dependencies = []
for line in (root / "PS2-LINK-DEPENDENCIES.txt").read_text().splitlines():
    if not line.strip():
        continue
    name = line.split("\t", 1)[0]
    link_dependencies.append(name)
if len(link_dependencies) != len(set(link_dependencies)):
    raise SystemExit("PS2 link-order manifest contains duplicate archives")
if "libPCSX2.a" not in link_dependencies or "libPOCKETSTATION_PS2_HOST_ADAPTER.a" not in link_dependencies:
    raise SystemExit("PS2 link-order manifest is missing the core or host adapter")
for name in link_dependencies:
    candidate = root / name if name in ("libPCSX2.a", "libPOCKETSTATION_PS2_HOST_ADAPTER.a") else root / "lib" / name
    if not candidate.is_file() or candidate.stat().st_size == 0:
        raise SystemExit(f"Link-order dependency is missing: {name}")

checksummed = set()
for line in (root / "SHA256SUMS.txt").read_text().splitlines():
    if not line.strip():
        continue
    digest, filename = line.split(None, 1)
    target = Path(filename.strip().lstrip("*"))
    if not target.is_absolute():
        target = Path.cwd() / target
    if not target.is_file():
        target = root / target.name
    actual = hashlib.sha256(target.read_bytes()).hexdigest()
    if actual != digest:
        raise SystemExit(f"SHA-256 mismatch: {target}")
    checksummed.add(target.resolve())

# SHA256SUMS.txt is the checksum index itself and must not checksum itself.
for path in required:
    if path.name == "SHA256SUMS.txt":
        continue
    if path.resolve() not in checksummed:
        raise SystemExit(f"Required PS2 artifact is absent from SHA256SUMS.txt: {path.name}")

link_report = (root / "PS2-LINK-SMOKE-REPORT.txt").read_text()
if ("Final-link smoke: SUCCESS" not in link_report or "Architecture: arm64" not in link_report or
        "transitive SDL3/static dependencies" not in link_report):
    raise SystemExit("PS2 final-link smoke report is missing or incomplete")

print(f"PS2 artifact verification: PASS ({len(libraries)} static libraries, {len(link_dependencies)} ordered link dependencies, {len(expected)} C ABI exports, {len(checksummed)} checksums)")
