"""Cross-build the M0 images that carry src/bl808/kernel/tls.nim and inspect
what was linked. Nothing is flashed or run: these are link and layout checks
for the vendored Mbed TLS, its hardware providers and the Wi-Fi firmware
sharing one copy of it."""

from pathlib import Path
import re
import shutil
import subprocess

import pytest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "tools/test_tls_m0_link.nim"
GCC = shutil.which("riscv64-unknown-elf-gcc")
NM = shutil.which("riscv64-unknown-elf-nm")
NIM = shutil.which("nim")
SDK = ROOT / "build/bl_iot_sdk_b773b3f/components/security/wpa_supplicant"

pytestmark = pytest.mark.skipif(not GCC or not NM or not NIM,
                                reason="needs Nim and the RISC-V toolchain")

# m0_wifi_http_server as tools/hardware_validation.json builds it, with
# placeholder credentials.
WIFI_HTTP_SERVER = [
    "-d:tlsLinkWithWifi", "-d:WifiSsid=placeholder-ssid", "-d:WifiPassword=placeholder-password",
    "-d:bl808WifiHttpServer=1", "-d:bl808WifiNimFw=1", "-d:bl808WifiUseBl808Rf=1",
    "-d:bl808WifiNativeWlanCalibration=1", "-d:bl808WifiRealLwip=1", "-d:bl808WifiRealLwipTcp=1",
    "-d:bl808WifiRxPbufInput=1", "-d:HwValidationLogExternalBuffer=1",
    "-d:HwValidationLogSection=.psrambss.jtaglog",
]


def link(tmp_path: Path, *defines: str, source: Path = SOURCE) -> dict[str, list[tuple[int, str]]]:
    """Build the image; return its symbols as name -> [(address, kind)]."""
    elf = tmp_path / "image.elf"
    result = subprocess.run(
        [NIM, "c", "-d:bl808m0", "-d:bl808kernel", "--hints:off", "--warnings:off", *defines,
         f"--nimcache:{tmp_path / 'cache'}", f"--out:{elf}", str(source)],
        cwd=ROOT, capture_output=True, text=True, timeout=900)
    assert result.returncode == 0, (result.stdout + result.stderr)[-4000:]
    symbols: dict[str, list[tuple[int, str]]] = {}
    for line in subprocess.run([NM, str(elf)], capture_output=True, text=True, check=True).stdout.splitlines():
        match = re.fullmatch(r"([0-9a-f]+) (\w) (\S+)", line)
        if match:
            # Nim mangles module-level names; keep the readable prefix.
            name = match[3].split("__")[0]
            if "ZmbedtlsZshared95sha_" in match[3]:
                name = f"sharedSha.{name}"
            symbols.setdefault(name, []).append((int(match[1], 16), match[2]))
    return symbols


HARDWARE = ["bl808_mbedtls_sha256_process", "bl808_software_sha256_process",
            "bl808_mbedtls_sha512_process", "bl808_software_sha512_process",
            "bl808_mbedtls_aes_encrypt", "bl808_software_aes_encrypt",
            "bl808_mbedtls_p256_mul", "bl808_software_ecp_mul_restartable",
            "bl808_software_ecp_muladd_restartable", "bflb_sec_ecdh_get_encrypt_key",
            "bl808_mbedtls_rsa_exp_mod", "bl808_software_mpi_exp_mod_unsafe", "bflb_pka_mexp"]
CLIENT = ["mbedtls_ssl_handshake", "mbedtls_ssl_read", "mbedtls_ssl_write", "psa_crypto_init",
          "mbedtls_x509_crt_parse_der", "mbedtls_gcm_crypt_and_tag", "mbedtls_ecp_mul",
          "mbedtls_internal_sha256_process", "mbedtls_internal_sha512_process",
          "mbedtls_internal_aes_encrypt", "mbedtls_ecp_muladd_restartable",
          "mbedtls_mpi_exp_mod_unsafe",
          "mbedtls_hardware_poll"]           # the TRNG is the entropy source either way


def test_tls_client_links_with_the_hardware_providers(tmp_path: Path) -> None:
    symbols = link(tmp_path)
    software = {"bl808_software_sha256_process", "bl808_software_sha512_process",
                "bl808_software_aes_encrypt", "bl808_gcm_reference",
                "bl808_software_gcm_crypt_and_tag", "bl808_software_gcm_auth_decrypt"}
    dma_only = ["bl808_mbedtls_aes_decrypt", "bl808_gcm_hash", "bl808_gcm_crypt_blocks"]
    for name in CLIENT + [name for name in HARDWARE if name not in software] + dma_only:
        assert name in symbols, name
    assert software.isdisjoint(symbols)
    assert "mbedtls_platform_entropy_poll" not in symbols   # no OS entropy on the chip
    assert "gcmDestination" not in symbols
    for name in ("sharedSha.link", "sharedSha.input", "aesDescriptor", "aesSource",
                 "aesDestination", "gcmAesLink", "gcmMacLink", "gcmSource"):
        (address, _), = symbols[name]
        assert address % 16 == 0 and 0x2203_0000 <= address < 0x2203_2000, (name, hex(address))


def test_tls_client_links_in_software_only(tmp_path: Path) -> None:
    symbols = link(tmp_path, "-d:bl808MbedTlsSoftware")
    for name in CLIENT:
        assert name in symbols, name
    for name in HARDWARE:
        assert name not in symbols, name


@pytest.mark.skipif(not SDK.is_dir(), reason="needs the pinned BL808 SDK cache for the Wi-Fi host")
@pytest.mark.parametrize("dma_aes", [False, True])
def test_wifi_and_tls_share_one_mbedtls(tmp_path: Path, dma_aes: bool) -> None:
    flags = [] if dma_aes else ["-d:bl808MbedTlsAesSoftware"]
    symbols = link(tmp_path, *WIFI_HTTP_SERVER, *flags)
    displaced = ["bl808_software_sha256_process", "bl808_software_sha512_process"]
    wifi = ["wifiConnect", "derivePbkdf2",
            "mbedtls_sha1_update", "mbedtls_md5_update", "bl808_mbedtls_sha1_process",
            "bl808_mbedtls_md5_process"]
    if dma_aes:
        displaced.append("bl808_software_aes_encrypt")
        wifi += ["bl808_mbedtls_aes_decrypt", "bl808_wifi_cmac_start", "bl808_wifi_cmac_update",
                 "bl808_wifi_cmac_finish", "bl808_gcm_hash", "bl808_gcm_crypt_blocks"]
        for name in ("FSb", "RSb", "FT0", "RT0", "AES_SBOX", "AES_RCON",
                     "wpa_aes_encrypt", "blcrypto_suite_aes_init", "last4",
                     "bl808_gcm_reference", "bl808_software_gcm_crypt_and_tag",
                     "bl808_software_gcm_auth_decrypt"):
            assert name not in symbols, name
    else:
        displaced += ["bl808_mbedtls_aes_encrypt", "bl808_software_aes_encrypt"]
    # Wi-Fi LTO can inline the public-key software veneers into the TLS
    # dispatchers. The underlying software operations must still be linked.
    software_math = {
        "bl808_software_ecp_mul_restartable": "ecp_mul_restartable_internal",
        "bl808_software_ecp_muladd_restartable": "ecp_add_mixed",
        "bl808_software_mpi_exp_mod_unsafe": "mbedtls_mpi_exp_mod_optionally_safe",
    }
    for name in CLIENT + [name for name in HARDWARE if name not in displaced] + wifi:
        if name in software_math:
            assert name in symbols or any(s == software_math[name] or
                                          s.startswith(software_math[name] + ".")
                                          for s in symbols), name
        else:
            assert name in symbols, name
    for name in displaced:
        assert name not in symbols, name
    for name in ("nimfw_dbg_crypto_pmk", "nimfw_dbg_m2_buf", "nimfw_dbg_tcpip_input_scan_raw",
                 "nimfw_dbg_tcpip_input_no_pbuf_raw", "nimfw_dbg_dhcp_cfm_status_log"):
        assert name not in symbols, name
    for name in ("nimfw_dbg_tcpip_input_calls", "nimfw_dbg_tcpip_input_no_pbuf",
                 "nimfw_dbg_dhcp_cfm_ack_ok"):
        assert name in symbols, name
    # One definition of every library function: the supplicant and the TLS
    # client call the same code.
    duplicated = [name for name, entries in symbols.items()
                  if name.startswith(("mbedtls_", "psa_")) and
                  sum(1 for _, kind in entries if kind == "T") > 1]
    assert not duplicated, duplicated
    # The engines' DMA descriptors and blocks sit in uncached WRAM.
    dma = ["sharedSha.link", "sharedSha.input"]
    if dma_aes:
        dma += ["aesDescriptor", "aesSource", "aesDestination"]
    for name in dma:
        (address, _), = symbols[name]
        assert 0x2203_0000 <= address < 0x2205_8000, (name, hex(address))


@pytest.mark.skipif(not SDK.is_dir(), reason="needs the pinned BL808 SDK cache for the Wi-Fi host")
@pytest.mark.parametrize("tls_hardware", [True, False])
def test_wifi_sae_shares_tls_math_with_software_point_operations(
    tmp_path: Path, tls_hardware: bool,
) -> None:
    gcc_nm = shutil.which("riscv64-unknown-elf-gcc-nm")
    if not gcc_nm:
        pytest.skip("needs gcc-nm to inspect the supplicant LTO object")
    flags = [] if tls_hardware else ["-d:bl808MbedTlsSoftware"]
    symbols = link(tmp_path, *WIFI_HTTP_SERVER, *flags)
    assert {"secp256r1_p", "secp384r1_T", "curve25519_p"} <= symbols.keys()
    assert not any(name.startswith(("blcrypto_suite_mpi_", "blcrypto_suite_ecp_"))
                   for name in symbols)

    # Inspect the adapter before LTO inlines it into SAE. The TLS PKA entry
    # points can still be present in the image for TLS callers.
    adapter, = (tmp_path / "cache").glob("*wifi_mbedtls_sae.c.o")
    output = subprocess.check_output([gcc_nm, "--undefined-only", adapter], text=True)
    imports = {line.split()[-1] for line in output.splitlines() if line.strip()}
    software_hooks = {"bl808_software_ecp_mul", "bl808_software_ecp_muladd"}
    tls_hooks = {"mbedtls_ecp_mul", "mbedtls_ecp_muladd"}
    assert {"bl808_ecp_add_sae", "os_get_random"} <= imports
    if tls_hardware:
        assert software_hooks <= imports and tls_hooks.isdisjoint(imports)
    else:
        assert tls_hooks <= imports and software_hooks.isdisjoint(imports)


@pytest.mark.skipif(not SDK.is_dir(), reason="needs the pinned BL808 SDK cache for the Wi-Fi host")
def test_standalone_wifi_links_compact_sae_math(tmp_path: Path) -> None:
    symbols = link(tmp_path, "-d:bl808WifiNimFw", "-d:bl808WifiUseBl808Rf",
                   "-d:bl808WifiNativeWlanCalibration", "-d:bl808WifiRealLwip",
                   "-d:bl808WifiRealLwipTcp", "-d:bl808WifiRxPbufInput",
                   source=ROOT / "tools/wifi_footprint_probe.nim")
    assert "secp256r1_p" in symbols
    assert not any(name.startswith(("secp256r1_T", "secp384r1_", "curve25519_",
                                    "blcrypto_suite_mpi_", "blcrypto_suite_ecp_"))
                   for name in symbols)
