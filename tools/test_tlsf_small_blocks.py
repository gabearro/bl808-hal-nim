"""Check reuse and diagnostics for allocations below the old minimum size."""

from pathlib import Path
import shutil
import subprocess

import pytest


ROOT = Path(__file__).resolve().parents[1]


@pytest.mark.parametrize("flags", [[], ["-DTLSF_NO_FREE_HISTORY"], ["-DTLSF_POISON_FREED"],
                                   ["-DTLSF_ARENA_LIMIT_LOG2=16"]])
def test_small_allocations_reuse_and_coalesce(tmp_path: Path, flags: list[str]) -> None:
    cc = shutil.which("cc")
    if cc is None:
        pytest.skip("C compiler required")
    source = tmp_path / "small_blocks.c"
    source.write_text(r'''
#include <assert.h>
#include <stdalign.h>

#define malloc test_malloc_wrapper
#define free test_free_wrapper
#define realloc test_realloc_wrapper
#define calloc test_calloc_wrapper
#define _sbrk test_sbrk
#include "src/bl808/kernel/tlsf.c"

int main(void) {
    alignas(8) static unsigned char arena[8192];
    tlsf_init(arena, arena + sizeof(arena));

    uint8_t *tiny = tlsf_malloc(4);
    uint8_t *medium = tlsf_malloc(12);
    uint8_t *large = tlsf_malloc(20);
    void *guard = tlsf_malloc(28);
    assert(tiny && medium && large && guard);
    assert(tlsf_get_used() == 4 * BLOCK_OVERHEAD + BLOCK_SIZE_MIN + 16 + 24 + 32);
    assert(tlsf_check_heap());

    tlsf_free(tiny);
    tlsf_free(large);
    assert(tlsf_malloc(20) == large);
    assert(tlsf_malloc(4) == tiny);
    tlsf_free(large);

    memset(medium, 0xA9, 12);
    assert(tlsf_realloc(medium, 24) == medium);
    for (size_t i = 0; i < 12; i++) assert(medium[i] == 0xA9);
    assert(tlsf_check_heap());

    tiny[4] ^= 1;
    tlsf_free(tiny);
    assert(tlsf_get_canary_fail_count() == 1);
    if (BLOCK_SIZE_MIN == 8) {
        assert(tlsf_get_last_canary_fail_data(2) == 0);
    }
    tlsf_free(tiny);
    assert(tlsf_get_double_free_count() == 1);

    tlsf_free(medium);
    tlsf_free(guard);
    assert(tlsf_get_used() == 0);
    assert(tlsf_check_heap());

    /* Keep one allocated block between neighbors and exercise every
       aligned class on both sides of the compact rows. */
    void *slots[23], *guards[23];
    for (size_t i = 0; i < 23; i++) {
        slots[i] = tlsf_malloc(8 * i + 12);
        guards[i] = tlsf_malloc(8);
        assert(slots[i] && guards[i]);
    }
    for (size_t i = 0; i < 23; i++) tlsf_free(slots[i]);
    for (size_t i = 0; i < 23; i++) assert(tlsf_malloc(8 * i + 12) == slots[i]);
    for (size_t i = 0; i < 23; i++) {
        tlsf_free(slots[i]);
        tlsf_free(guards[i]);
    }
    assert(tlsf_get_used() == 0 && tlsf_check_heap());

#if TLSF_ARENA_LIMIT_LOG2 == 16
    alignas(8) static unsigned char large_arena[65536 + 8];
    tlsf_init(large_arena, large_arena + 65536);
    assert(tlsf_get_total() == 65536);
    void *top_row = tlsf_malloc(61440);
    assert(top_row && tlsf_check_heap());
    tlsf_free(top_row);
    assert(tlsf_get_used() == 0 && tlsf_check_heap());

    tlsf_init(large_arena, large_arena + sizeof(large_arena));
    assert(tlsf_get_total() == 0 && tlsf_malloc(8) == NULL);
#endif
}
''')
    binary = tmp_path / "small_blocks"
    subprocess.run(
        [cc, "-std=c11", "-O2", "-fno-builtin", "-I", str(ROOT), *flags,
         str(source), "-o", str(binary)],
        check=True,
        capture_output=True,
    )
    subprocess.run([str(binary)], check=True)
