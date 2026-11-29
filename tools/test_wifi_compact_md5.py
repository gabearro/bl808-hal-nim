"""Check the compact Wi-Fi MD5 block through Mbed TLS's streaming code."""

import ctypes
import hashlib
import random
import shutil
import subprocess
from pathlib import Path

import pytest


ROOT = Path(__file__).resolve().parents[1]
WIFI = ROOT / "src/bl808/wifi"
LIBRARY = ROOT / "vendor/mbedtls/library"


def test_compact_md5_matches_reference(tmp_path: Path) -> None:
    cc = shutil.which("cc")
    if cc is None:
        pytest.skip("C compiler required")
    sources = [LIBRARY / name for name in ("md5.c", "platform.c", "platform_util.c")]
    sources.append(WIFI / "mbedtls_md5_block.c")
    shared = tmp_path / "hashes.so"
    command = [cc, "-shared", "-fPIC", "-Os",
               "-I", str(LIBRARY.parent / "include"), "-I", str(ROOT / "src/bl808/mbedtls"),
               '-DMBEDTLS_CONFIG_FILE="bl808_mbedtls_config.h"', "-DMBEDTLS_MD5_PROCESS_ALT",
               *map(str, sources), "-o", str(shared)]
    result = subprocess.run(command, text=True, capture_output=True)
    assert result.returncode == 0, result.stderr

    library = ctypes.CDLL(str(shared))
    digest = library.mbedtls_md5
    digest.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_void_p]
    digest.restype = ctypes.c_int
    rng = random.Random(808)
    lengths = [*range(130), 511, 512, 1024, 8193, 65536]
    for length in lengths:
        data = rng.randbytes(length)
        output = ctypes.create_string_buffer(16)
        assert digest(data, len(data), output) == 0
        assert output.raw == hashlib.md5(data).digest(), length
