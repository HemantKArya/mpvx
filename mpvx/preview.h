/* SPDX-License-Identifier: LGPL-2.1-or-later
 * One worker owns each zero-initialized preview. See README for lifetime.
 */
#ifndef MPVX_PREVIEW_H
#define MPVX_PREVIEW_H
#include <mpv/client.h>
#include <math.h>
#include <stdbool.h>

typedef struct {
    mpv_handle *player;
    mpv_node image;
    double bucket;
    // image owns the current frame. The other slots own previous frames.
    mpv_node previous[7];
    double timestamps[7];
    unsigned next;
} mpvx_preview;

static inline void mpvx_preview_close(mpvx_preview *p)
{
    mpv_free_node_contents(&p->image);
    for (int i = 0; i < 7; i++)
        mpv_free_node_contents(&p->previous[i]);
    *p = (mpvx_preview){0};
}

// Borrow the active handle for this media item. Close on file/track change.
static inline int mpvx_preview_attach(mpvx_preview *p, mpv_handle *player)
{
    if (!player || p->player)
        return MPV_ERROR_INVALID_PARAMETER;
    p->player = player;
    return 0;
}

// The caller borrows p->image until the next different bucket or close.
static inline int mpvx_preview_get(mpvx_preview *p, double seconds)
{
    if (!p->player || !isfinite(seconds) || seconds < 0 || seconds > 1e9)
        return MPV_ERROR_INVALID_PARAMETER;
    double bucket = (int64_t)(seconds * 2) * 0.5;
    if (p->image.format == MPV_FORMAT_NODE_MAP && p->bucket == bucket)
        return 0;
    for (int i = 0; i < 7; i++) {
        if (p->previous[i].format == MPV_FORMAT_NODE_MAP && p->timestamps[i] == bucket) {
            mpv_node hit = p->previous[i];
            p->previous[i] = p->image;
            p->timestamps[i] = p->bucket;
            p->image = hit;
            p->bucket = bucket;
            return 0;
        }
    }
    if (p->image.format == MPV_FORMAT_NODE_MAP) {
        unsigned slot = p->next++ % 7;
        mpv_free_node_contents(&p->previous[slot]);
        p->previous[slot] = p->image;
        p->timestamps[slot] = p->bucket;
    }
    p->image = (mpv_node){0};
    p->bucket = bucket;
    mpv_node args[] = {
        {.format=MPV_FORMAT_STRING, .u.string="seek-preview-image"},
        {.format=MPV_FORMAT_DOUBLE, .u.double_=bucket},
    };
    mpv_node_list list = {.values=args, .num=2};
    mpv_node cmd = {.format=MPV_FORMAT_NODE_ARRAY, .u.list=&list};
    return mpv_command_node(p->player, &cmd, &p->image);
}
#endif
