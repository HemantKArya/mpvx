// SPDX-License-Identifier: LGPL-2.1-or-later
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "config.h"
#include "common/common.h"
#include "common/global.h"
#include "options/path.h"
#include "misc/path_utils.h"
#include "mpv_talloc.h"
#include "spool.h"

int main(void)
{
    FILE *file = tmpfile();
    assert(file);
    struct mpvx_spool *sp = calloc(1, sizeof(*sp) + 2 * sizeof(struct mpvx_slot));
    assert(sp);
    sp->slots = 2;
    sp->fd = fileno(file);
    uint8_t data[MPVX_BLOCK];
    memset(data, 0x37, sizeof(data));
    spool_store(sp, 0, data, 17);
    assert(!spool_has(sp, 0));
    spool_store(sp, 17, data + 17, sizeof(data) - 17);
    uint8_t out[16];
    assert(spool_load(sp, MPVX_BLOCK - 7, out, 16) == 7);
    assert(!memcmp(data, out, 7));
    spool_store(sp, 2 * MPVX_BLOCK, data, sizeof(data));
    assert(!spool_has(sp, 0));
    assert(spool_has(sp, 2 * MPVX_BLOCK));
    assert(pwrite(sp->fd, "!", 1, 5) == 1);
    assert(!spool_load(sp, 2 * MPVX_BLOCK, out, 16));
    assert(!spool_has(sp, 2 * MPVX_BLOCK));
    fclose(file);
    free(sp);
}
