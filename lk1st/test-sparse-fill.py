#!/usr/bin/env python3
"""Compile the *patched* LK sparse flash entry point against a mock MMC device."""
import pathlib
import subprocess
import sys
import tempfile

lk = pathlib.Path(sys.argv[1]).resolve()
src = (lk / "app/aboot/aboot.c").read_text()
start = src.index("void cmd_flash_mmc_sparse_img(")
end = src.index("\nstatic bool CheckVirtualAbCriticalPartition", start)
function = src[start:end]

preamble = r'''
#include <assert.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <stdio.h>
#include "sparse_format.h"

#define CACHE_LINE 64U
#define ROUNDUP(x, a) (((x) + ((a)-1)) & ~((a)-1))
#define INVALID_PTN (-1)
#define dprintf(...) ((void)0)

static uint64_t partition_offset, partition_size, next_address, written;
static uint32_t expected_value, sector_size, allocation_limit;
static unsigned write_calls, fail_write, failures, okays, allocations;
static unsigned live_allocations;

static void fastboot_fail(const char *msg)
{
    assert(msg && *msg);
    failures++;
}
static void fastboot_okay(const char *msg) { (void)msg; okays++; }
static int partition_get_index(const char *arg) { assert(!strcmp(arg, "rootfs")); return 0; }
static uint64_t partition_get_offset(int index) { assert(index == 0); return partition_offset; }
static uint64_t partition_get_size(int index) { assert(index == 0); return partition_size; }
static uint8_t partition_get_lun(int index) { assert(index == 0); return 0; }
static void mmc_set_lun(uint8_t lun) { assert(lun == 0); }
static uint32_t mmc_get_device_blocksize(void) { return sector_size; }

static void *mock_memalign(size_t alignment, size_t len)
{
    void *ptr = NULL;
    allocations++;
    assert(len > 0 && len <= 1024U * 1024U);
    if (len > allocation_limit)
        return NULL;
    assert(live_allocations == 0);
    assert(!posix_memalign(&ptr, alignment, len));
    live_allocations++;
    return ptr;
}
static void mock_free(void *ptr)
{
    assert(ptr && live_allocations == 1);
    live_allocations--;
    free(ptr);
}
#define memalign mock_memalign
#define free mock_free
static uint32_t mmc_write(uint64_t addr, uint32_t len, void *in)
{
    uint32_t *words = in;
    write_calls++;
    assert(addr >= partition_offset && addr == next_address);
    assert(addr - partition_offset <= partition_size);
    assert(len <= partition_size - (addr - partition_offset));
    assert(len > 0 && len <= 1024U * 1024U);
    assert(!(addr % sector_size) && !(len % sector_size));
    assert(words[0] == expected_value);
    assert(words[len / 8] == expected_value);
    assert(words[len / 4 - 1] == expected_value);
    if (fail_write && write_calls == fail_write) return 1;
    next_address += len;
    written += len;
    return 0;
}
'''

tests = r'''
static unsigned char blob[256];
static size_t pos;

static void reset(uint64_t bytes, uint64_t skip, uint32_t pattern)
{
    assert(!live_allocations);
    partition_offset = 1024U * 1024U;
    partition_size = bytes;
    next_address = partition_offset + skip;
    expected_value = pattern;
    sector_size = 512;
    allocation_limit = 1024U * 1024U;
    written = write_calls = fail_write = failures = okays = allocations = 0;
}
static void header(uint32_t block_size, uint32_t blocks, uint32_t chunks)
{
    sparse_header_t h = {SPARSE_HEADER_MAGIC, 1, 0, sizeof(h),
                         sizeof(chunk_header_t), block_size, blocks, chunks, 0};
    memcpy(blob, &h, sizeof(h));
    pos = sizeof(h);
}
static void chunk(uint16_t type, uint32_t blocks, uint32_t pattern)
{
    chunk_header_t h = {type, 0, blocks, sizeof(h) + (type == CHUNK_TYPE_FILL ? 4 : 0)};
    assert(pos + h.total_sz <= sizeof(blob));
    memcpy(blob + pos, &h, sizeof(h));
    pos += sizeof(h);
    if (type == CHUNK_TYPE_FILL) {
        memcpy(blob + pos, &pattern, sizeof(pattern));
        pos += sizeof(pattern);
    }
}
static void run(void) { cmd_flash_mmc_sparse_img("rootfs", blob, pos); }
static void check_success(unsigned calls, uint64_t bytes)
{
    assert(!failures && okays == 1 && !live_allocations);
    assert(write_calls == calls && written == bytes);
}
static void check_fail(unsigned calls)
{
    assert(failures == 1 && !okays && !live_allocations);
    assert(write_calls == calls);
}

int main(void)
{
    const uint32_t block = 4096;
    const uint64_t MiB = 1024U * 1024U;
    const uint32_t pattern = 0xdeadbeef;
    /* A single huge compressed FILL plus a sparse prefix skips actual sectors,
       with 64-bit address math covering >2 GiB. */
    const uint32_t large_blocks = 712582;
    reset((uint64_t)(large_blocks + 16) * block, 16 * block, 0);
    header(block, large_blocks + 16, 2);
    chunk(CHUNK_TYPE_DONT_CARE, 16, 0);
    chunk(CHUNK_TYPE_FILL, large_blocks, 0);
    run();
    check_success((large_blocks + 255) / 256, (uint64_t)large_blocks * block);
    printf("Large zero FILL: %u sparse blocks -> %u MMC writes\n", large_blocks, write_calls);

    /* Preserve nonzero patterns and partial final transfer. */
    reset(257 * block, 0, pattern);
    header(block, 257, 1); chunk(CHUNK_TYPE_FILL, 257, pattern);
    run(); check_success(2, 257 * block);

    /* Allocation may be constrained on a 512 MiB JZ03 bootloader. */
    reset(257 * block, 0, pattern);
    allocation_limit = 128U * 1024U;
    header(block, 257, 1); chunk(CHUNK_TYPE_FILL, 257, pattern);
    run(); check_success(9, 257 * block); assert(allocations >= 4);

    /* The cap remains 1 MiB even for very large sparse blocks. */
    reset(2 * MiB, 0, pattern);
    header(2 * MiB, 1, 1); chunk(CHUNK_TYPE_FILL, 1, pattern);
    run(); check_success(2, 2 * MiB);

    /* Sector alignment, not 1 MiB or sparse-block alignment, governs batches. */
    reset(3072U * 400, 0, pattern);
    header(3072, 400, 1); chunk(CHUNK_TYPE_FILL, 400, pattern);
    run(); check_success(2, 3072U * 400);

    /* Invalid or incomplete data must not overshoot the partition, silently
       accept a failed write or dereference a truncated fill value. */
    reset(257 * block, 0, pattern);
    header(block, 256, 1); chunk(CHUNK_TYPE_FILL, 257, pattern);
    run(); check_fail(0);

    reset(256 * block, 0, pattern);
    header(block, 257, 1); chunk(CHUNK_TYPE_FILL, 257, pattern);
    run(); check_fail(0);

    reset(257 * block, 0, pattern);
    header(block, 257, 1); chunk(CHUNK_TYPE_FILL, 257, pattern);
    pos--; run(); check_fail(0);

    reset(257 * block, 0, pattern);
    header(block, 257, 1); pos += sizeof(chunk_header_t) - 1;
    run(); check_fail(0);

    reset(3 * 4100U, 0, pattern);
    header(4100, 3, 1); chunk(CHUNK_TYPE_FILL, 3, pattern);
    run(); check_fail(0);

    reset(257 * block, 0, pattern);
    partition_offset = UINT64_MAX - 511;
    next_address = partition_offset;
    header(block, 257, 1); chunk(CHUNK_TYPE_FILL, 257, pattern);
    run(); check_fail(0);

    reset(257 * block, 0, pattern);
    allocation_limit = 0;
    header(block, 257, 1); chunk(CHUNK_TYPE_FILL, 257, pattern);
    run(); check_fail(0);

    reset(257 * block, 0, pattern);
    fail_write = 2;
    header(block, 257, 1); chunk(CHUNK_TYPE_FILL, 257, pattern);
    run(); check_fail(2); assert(written == MiB);

    reset(3 * block, 0, pattern);
    header(block, 3, 1); chunk(CHUNK_TYPE_FILL, 2, pattern);
    run(); check_fail(1); assert(written == 2 * block);

    puts("Sparse FILL tests passed (mock MMC; not hardware).");
    return 0;
}
'''

with tempfile.TemporaryDirectory() as directory:
    path = pathlib.Path(directory)
    (path / "test.c").write_text(preamble + function + tests)
    subprocess.run(
        ["cc", "-std=gnu11", "-O2", "-Wall", "-Wextra", "-Werror",
         "-I", str(lk / "app/aboot"), str(path / "test.c"),
         "-o", str(path / "test")],
        check=True,
    )
    subprocess.run([str(path / "test")], check=True)
