"""Compare the optimized WPA2 derivation with an independent PBKDF2."""

import hashlib
from pathlib import Path
import random
import shutil
import subprocess

import pytest

from test_wifi_disconnect_tx import ROOT


def literal(data: bytes) -> str:
    return "@[" + ", ".join(f"{byte}'u8" for byte in data) + "]" if data else "newSeq[uint8]()"


@pytest.mark.parametrize("flags", [[], ["-d:release"], ["--passC:-fsanitize=address",
                                                          "--passL:-fsanitize=address"]])
def test_wpa2_pmk_matches_reference(tmp_path: Path, flags: list[str]) -> None:
    mbedtls = ROOT / "vendor/mbedtls"
    nim = shutil.which("nim")
    if not nim or not (mbedtls / "library/sha1.c").is_file():
        pytest.skip("WPA2 derivation vectors require Nim and the vendored Mbed TLS")
    rng = random.Random(808)
    cases = [(b"password", b"IEEE"), (b"12345678", b""), (b"P" * 63, bytes(range(32))),
             (bytes(range(8)), b"binary key")]
    for length, ssid_len in [(8, 1), (9, 3), (11, 4), (12, 5), (31, 19), (48, 20), (63, 31)]:
        cases.append((bytes(rng.randrange(32, 127) for _ in range(length)),
                      rng.randbytes(ssid_len)))
    code = [
        "import bl808/wifi/wpa2_pmk",
        "import bl808/mbedtls/build  # include paths and the BL808 configuration",
        f'{{.compile: "{mbedtls}/library/sha1.c".}}',
        f'{{.compile: "{mbedtls}/library/platform.c".}}',
        f'{{.compile: "{mbedtls}/library/platform_util.c".}}',
        "proc sdkPbkdf2(passphrase, ssid: cstring; ssidLength: csize_t; "
        "iterations: cint; output: ptr uint8; outputLength: csize_t): cint "
        '{.importc: "pbkdf2_sha1", cdecl.}',
        "var pmk: Wpa2Pmk",
    ]
    for passphrase, ssid in cases:
        expected = hashlib.pbkdf2_hmac("sha1", passphrase, ssid, 4096, dklen=32)
        code.append(f"doAssert deriveWpa2Pmk({literal(passphrase)}, {literal(ssid)}, pmk)")
        code.append(f"doAssert @pmk == {literal(expected)}")
    # Exercise both PBKDF2 block boundaries with CPS-sized slices.
    for (passphrase, ssid), chunk in [(cases[0], 1), (cases[-1], 64),
                                      (cases[-2], 257)]:
        expected = hashlib.pbkdf2_hmac("sha1", passphrase, ssid, 4096, dklen=32)
        code.extend([
            "block:",
            "  var deriver: Wpa2PmkDeriver",
            f"  doAssert deriver.startWpa2PmkDeriver({literal(passphrase)}, {literal(ssid)})",
            "  var status = pmkPending",
            "  while status == pmkPending:",
            f"    status = deriver.stepWpa2PmkDeriver({chunk})",
            "  doAssert status == pmkReady",
            f"  doAssert @(deriver.pmk) == {literal(expected)}",
            "  deriver.clearWpa2PmkDeriver()",
            "  doAssert not deriver.finished",
        ])
    for length, ssid_len in [(7, 4), (64, 4), (8, 33)]:
        code.append(f"doAssert not deriveWpa2Pmk({literal(b'P' * length)}, "
                    f"{literal(b'S' * ssid_len)}, pmk)")
    # The C entry point also supports the SDK's inputs outside the WPA limits.
    for password_len, ssid_len, rounds in [
        (0, 0, 1), (7, 51, 2), (63, 52, 3), (64, 60, 64),
        (65, 64, 2), (100, 65, 5), (150, 257, 127), (8, 32, 4096),
    ]:
        password = bytes(rng.randrange(1, 256) for _ in range(password_len))
        ssid = rng.randbytes(ssid_len)
        expected = hashlib.pbkdf2_hmac("sha1", password, ssid, rounds, dklen=32)
        code.extend([
            "block:",
            f"  var password = {literal(password + bytes(1))}",
            f"  var salt = {literal(ssid + bytes(1))}",
            "  doAssert sdkPbkdf2(cast[cstring](addr password[0]), "
            f"cast[cstring](addr salt[0]), {ssid_len}, {rounds}, addr pmk[0], 32) == 0",
            f"  doAssert @pmk == {literal(expected)}",
        ])
    code.extend([
        'let password = "password"',
        'let ssid = "IEEE"',
        'var deriver: Wpa2PmkDeriver',
        'doAssert deriver.startWpa2PmkDeriver(toOpenArrayByte(password, 0, 7), '
        'toOpenArrayByte(ssid, 0, 3))',
        'doAssert deriver.stepWpa2PmkDeriver(8192) == pmkReady',
        'let prepared = deriver.pmk',
        'doAssert deriver.cachePreparedWpa2Pmk(toOpenArrayByte(password, 0, 7), '
        'toOpenArrayByte(ssid, 0, 3))',
        'doAssert sdkPbkdf2(password.cstring, ssid.cstring, 4, 4096, addr pmk[0], 32) == 0',
        'doAssert pmk == prepared',
        'doAssert sdkPbkdf2(password.cstring, ssid.cstring, 4, 0, addr pmk[0], 32) == -1',
        'doAssert sdkPbkdf2(password.cstring, ssid.cstring, 4, 1, addr pmk[0], 31) == -1',
        'doAssert pmk == prepared',
    ])
    source = tmp_path / "pmk_vectors.nim"
    source.write_text("\n".join(code) + "\n")
    result = subprocess.run(
        [nim, "c", "-r", "--skipParentCfg", "--skipProjCfg", "--skipUserCfg",
         "--assertions:on", "-d:bl808m0", "-d:bl808WifiNimFw", "-d:bl808MbedTlsSoftware",
         f"--path:{ROOT / 'src'}",
         f"--nimcache:{tmp_path / 'cache'}", *flags, str(source)],
        capture_output=True, text=True, timeout=60, cwd=ROOT,
    )
    assert result.returncode == 0, result.stdout + result.stderr
