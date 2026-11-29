"""Verify WPA key wrap and CMAC with real AES and injected block failures."""

import ctypes
from pathlib import Path
import random
import shutil
import subprocess

import pytest


ROOT = Path(__file__).resolve().parents[1]
MBEDTLS = ROOT / "vendor/mbedtls"
AES_FAILURE = -0x0070


@pytest.fixture(scope="module")
def wpa_crypto(tmp_path_factory):
    cc = shutil.which("cc")
    if cc is None:
        pytest.skip("C compiler required")
    work = tmp_path_factory.mktemp("wpa_aes")
    adapter = work / "wpa_aes.o"
    faults = work / "faults.c"
    faults.write_text("""
#include <mbedtls/aes.h>
static unsigned blocks_until_fault;

void fail_wpa_aes_block(unsigned block)
{
    blocks_until_fault = block;
}

int test_aes_crypt_ecb(mbedtls_aes_context *ctx, int mode,
                      const unsigned char input[16], unsigned char output[16])
{
    if (blocks_until_fault != 0 && --blocks_until_fault == 0) {
        return -0x0070;
    }
    return mbedtls_aes_crypt_ecb(ctx, mode, input, output);
}
""")
    cc_cmd = [
        cc, "-std=c99", "-O2", "-fPIC", "-I", str(MBEDTLS / "include"),
        "-I", str(ROOT / "src/bl808/mbedtls"),
        '-DMBEDTLS_CONFIG_FILE="bl808_mbedtls_config.h"',
    ]
    subprocess.run(cc_cmd + [
        "-Dmbedtls_aes_crypt_ecb=test_aes_crypt_ecb", "-c",
        str(ROOT / "src/bl808/wifi/wpa_aes.c"), "-o", str(adapter),
    ], check=True, capture_output=True)
    shared = work / "wpa_aes.so"
    sources = [MBEDTLS / "library" / name for name in ("aes.c", "platform.c", "platform_util.c")]
    subprocess.run(cc_cmd + [
        "-shared", str(adapter), str(faults), *map(str, sources), "-o", str(shared),
    ], check=True, capture_output=True)
    library = ctypes.CDLL(str(shared))
    for func in (library.aes_wrap, library.aes_unwrap):
        func.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p]
        func.restype = ctypes.c_int
    library.omac1_aes_vector.argtypes = [
        ctypes.c_char_p, ctypes.c_size_t, ctypes.c_size_t, ctypes.POINTER(ctypes.c_char_p),
        ctypes.POINTER(ctypes.c_size_t), ctypes.c_void_p,
    ]
    library.omac1_aes_vector.restype = ctypes.c_int
    library.fail_wpa_aes_block.argtypes = [ctypes.c_uint]
    library.fail_wpa_aes_block.restype = None
    return library


def test_key_wrap_known_answer_and_block_failure(wpa_crypto):
    key = bytes.fromhex("000102030405060708090a0b0c0d0e0f")
    plain = bytes.fromhex("00112233445566778899aabbccddeeff")
    cipher = bytes.fromhex("1fa68b0a8112b447aef34bd8fb5a7b829d3e862371d2cfe5")
    # Both directions support overlapping input/output, including the EAPOL case.
    buffer = ctypes.create_string_buffer(plain + bytes(8), 24)
    assert wpa_crypto.aes_wrap(key, 2, buffer, buffer) == 0
    assert buffer.raw == cipher
    assert wpa_crypto.aes_unwrap(key, 2, buffer, buffer) == 0
    assert buffer.raw[:16] == plain

    for fail_at in (1, 6, 12):
        for operation, input_data, output_len in (
            (wpa_crypto.aes_wrap, plain, 24), (wpa_crypto.aes_unwrap, cipher, 16),
        ):
            out = ctypes.create_string_buffer(b"!" * (output_len + 1), output_len + 1)
            wpa_crypto.fail_wpa_aes_block(fail_at)
            assert operation(key, 2, input_data, out) == AES_FAILURE
            assert out.raw == bytes(output_len) + b"!"
    corrupt = bytes([cipher[0] ^ 1]) + cipher[1:]
    out = ctypes.create_string_buffer(b"!" * 16, 16)
    assert wpa_crypto.aes_unwrap(key, 2, corrupt, out) != 0
    assert out.raw == bytes(16)


def test_key_wrap_counters_above_one_byte(wpa_crypto):
    keywrap = pytest.importorskip("cryptography.hazmat.primitives.keywrap")

    rng = random.Random(808)
    for blocks in (2, 32, 43, 64):
        key, plain = rng.randbytes(16), rng.randbytes(8 * blocks)
        cipher = keywrap.aes_key_wrap(key, plain)
        out = ctypes.create_string_buffer(len(cipher))
        assert wpa_crypto.aes_wrap(key, blocks, plain, out) == 0
        assert out.raw == cipher
        assert wpa_crypto.aes_unwrap(key, blocks, out, out) == 0
        assert out.raw[:len(plain)] == plain


def cmac(wpa_crypto, key, fragments, output):
    buffers = (ctypes.c_char_p * len(fragments))(*fragments)
    lengths = (ctypes.c_size_t * len(fragments))(*(len(data or b"") for data in fragments))
    return wpa_crypto.omac1_aes_vector(key, len(key), len(fragments), buffers, lengths, output)


def test_cmac_fragmentation_and_block_failure(wpa_crypto):
    pytest.importorskip("cryptography")
    from cryptography.hazmat.primitives.ciphers.algorithms import AES
    from cryptography.hazmat.primitives.cmac import CMAC

    rng = random.Random(0xCC4C)
    for width in (16, 24, 32):
        key = rng.randbytes(width)
        for length in (0, 1, 15, 16, 17, 31, 32, 33, 1500):
            data = rng.randbytes(length)
            reference = CMAC(AES(key))
            reference.update(data)
            out = ctypes.create_string_buffer(16)
            fragments = [None, *[data[i:i + 7] for i in range(0, length, 7)], None]
            assert cmac(wpa_crypto, key, fragments, out) == 0
            assert out.raw == reference.finalize()

    key = bytes(16)
    # A 33-byte message needs two data block encryptions, a subkey and a tag.
    for fail_at in range(1, 5):
        out = ctypes.create_string_buffer(b"!" * 16, 16)
        wpa_crypto.fail_wpa_aes_block(fail_at)
        assert cmac(wpa_crypto, key, [bytes(33)], out) == AES_FAILURE
        assert out.raw == b"!" * 16
