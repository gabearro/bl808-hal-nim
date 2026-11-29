#!/usr/bin/env python3
"""Compare the linked native and vendor BL808 Wi-Fi footprint probes."""

import argparse
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory


def footprint_from_sections(flash_bytes: int, sections: dict[str, int]) -> dict[str, int]:
    cached_ocram = sections.get(".data", 0) + sections[".bss"]
    wifi_wram = sections[".wifibss"]
    return {
        "flash_bytes": flash_bytes,
        "cached_ocram_bytes": cached_ocram,
        "wifi_wram_bytes": wifi_wram,
        "static_on_chip_ram_bytes": cached_ocram + wifi_wram,
    }


def footprint(elf: Path) -> dict[str, int]:
    listing = subprocess.check_output(
        ["riscv64-unknown-elf-size", "-A", elf], text=True
    )
    sections = {}
    for line in listing.splitlines():
        columns = line.split()
        if len(columns) == 3 and columns[0].startswith("."):
            sections[columns[0]] = int(columns[1])
    with TemporaryDirectory() as tmp:
        image = Path(tmp) / "firmware.bin"
        subprocess.run(
            ["riscv64-unknown-elf-objcopy", "-O", "binary", elf, image], check=True
        )
        flash_bytes = image.stat().st_size
    return footprint_from_sections(flash_bytes, sections)


def archived_footprint(image: Path, link_map: Path) -> dict[str, int]:
    """Read the archived vendor image when its matching ELF is unavailable."""
    sections = {}
    image_start = None
    data_load = None
    for line in link_map.read_text().splitlines():
        match = re.match(
            r"^(\.(?:init|data|bss|wifibss))\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)(?:\s+load address 0x([0-9a-fA-F]+))?\b",
            line,
        )
        if match:
            name, address, size, load_address = match.groups()
            if name == ".init":
                image_start = int(address, 16)
            else:
                sections[name] = int(size, 16)
            if name == ".data" and load_address is not None:
                data_load = int(load_address, 16)
    if image_start is None or data_load is None:
        raise ValueError(f"Missing flash layout in {link_map}")
    expected_bytes = data_load + sections[".data"] - image_start
    if expected_bytes != image.stat().st_size:
        raise ValueError(f"{image} does not match {link_map}: "
                         f"{image.stat().st_size} != {expected_bytes} bytes")
    return footprint_from_sections(image.stat().st_size, sections)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vendor", type=Path, help="Linked vendor probe ELF or archived raw binary")
    parser.add_argument("native", type=Path, help="Linked native probe ELF")
    parser.add_argument("--vendor-map", type=Path,
                        help="Matching linker map, required when vendor is a raw binary")
    parser.add_argument(
        "--check", action="store_true", help="Fail if any native metric exceeds the vendor value"
    )
    args = parser.parse_args()
    if args.vendor.suffix == ".bin":
        if args.vendor_map is None:
            parser.error("--vendor-map is required for a vendor raw binary")
        vendor = archived_footprint(args.vendor, args.vendor_map)
    else:
        vendor = footprint(args.vendor)
    native = footprint(args.native)
    delta = {metric: size - vendor[metric] for metric, size in native.items()}
    meets_vendor_limit = all(value <= 0 for value in delta.values())
    print(json.dumps({
        "vendor": vendor,
        "native": native,
        "native_minus_vendor": delta,
        "meets_vendor_limit": meets_vendor_limit,
    }, indent=2))
    return int(args.check and not meets_vendor_limit)


if __name__ == "__main__":
    raise SystemExit(main())
