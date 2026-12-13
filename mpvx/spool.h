// SPDX-License-Identifier: LGPL-2.1-or-later
// One reader per stream. Never run file I/O on the shared curl thread.
#pragma once
#include <fcntl.h>
#include <libavutil/crc.h>
#include "misc/io_utils.h"
#include "osdep/io.h"

#define MPVX_BLOCK 65536
struct mpvx_slot {
    int64_t tag; // logical block number plus one, zero means invalid
    uint32_t crc;
};

struct mpvx_spool {
    int fd;
    int slots;
    int64_t next;
    uint8_t pending[MPVX_BLOCK];
    uint8_t scratch[MPVX_BLOCK];
    struct mpvx_slot index[];
};

static void spool_destroy(void *ptr)
{
    struct mpvx_spool *sp = ptr;
    close(sp->fd);
}

static struct mpvx_spool *spool_create(void *parent, struct mpv_global *g,
                                        int64_t limit)
{
    if (limit < MPVX_BLOCK)
        return NULL;
    char *dir = mp_find_user_file(NULL, g, "cache", "");
    if (!dir || !dir[0]) {
        talloc_free(dir);
        return NULL;
    }
    mp_mkdirp(dir);
    char *name = mp_path_join(dir, dir, "mpvx-spool-XXXXXX");
    int fd = mp_mkostemps(name, 0, O_CLOEXEC);
    if (fd >= 0 && unlink(name) < 0) {
        close(fd);
        unlink(name);
        fd = -1;
    }
    talloc_free(dir);
    if (fd < 0)
        return NULL;
    int slots = limit / MPVX_BLOCK;
    struct mpvx_spool *sp = talloc_zero_size(parent,
        sizeof(*sp) + slots * sizeof(struct mpvx_slot));
    sp->fd = fd;
    sp->slots = slots;
    talloc_set_destructor(sp, spool_destroy);
    return sp;
}

static uint32_t spool_crc(uint8_t *data)
{
    return av_crc(av_crc_get_table(AV_CRC_32_IEEE_LE), 0, data, MPVX_BLOCK);
}

static void spool_store(struct mpvx_spool *sp, int64_t pos, uint8_t *src, int len)
{
    if (!sp || pos < 0 || pos > INT64_MAX - len)
        return;
    while (len > 0) {
        int offset = pos % MPVX_BLOCK;
        int n = MPMIN(len, MPVX_BLOCK - offset);
        // Skip an incomplete leading block after a nonsequential read.
        if (!offset || sp->next == pos) {
            memcpy(sp->pending + offset, src, n);
            sp->next = pos + n;
            if (offset + n == MPVX_BLOCK) {
                int64_t block = pos / MPVX_BLOCK;
                int i = block % sp->slots;
                sp->index[i].tag = 0;
                off_t at = (off_t)i * MPVX_BLOCK;
                if (lseek(sp->fd, at, SEEK_SET) == at &&
                    write(sp->fd, sp->pending, MPVX_BLOCK) == MPVX_BLOCK) {
                    sp->index[i].crc = spool_crc(sp->pending);
                    sp->index[i].tag = block + 1;
                }
            }
        }
        pos += n;
        src += n;
        len -= n;
    }
}

static bool spool_has(struct mpvx_spool *sp, int64_t pos)
{
    int64_t block = pos / MPVX_BLOCK;
    return sp && pos >= 0 && sp->index[block % sp->slots].tag == block + 1;
}

static int spool_load(struct mpvx_spool *sp, int64_t pos, void *dst, int len)
{
    if (!spool_has(sp, pos))
        return 0;
    int i = (pos / MPVX_BLOCK) % sp->slots;
    off_t at = (off_t)i * MPVX_BLOCK;
    if (lseek(sp->fd, at, SEEK_SET) != at ||
        read(sp->fd, sp->scratch, MPVX_BLOCK) != MPVX_BLOCK ||
        spool_crc(sp->scratch) != sp->index[i].crc) {
        sp->index[i].tag = 0;
        return 0;
    }
    int offset = pos % MPVX_BLOCK;
    int n = MPMIN(len, MPVX_BLOCK - offset);
    memcpy(dst, sp->scratch + offset, n);
    return n;
}
