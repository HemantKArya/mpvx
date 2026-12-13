#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "preview.h"

int main(int argc, char **argv)
{
    assert(argc == 2 || argc == 3);
    mpvx_preview p = {0};
    mpv_handle *player = mpv_create();
    assert(player);
    const char *opts[][2] = {
        {"vo", "null"}, {"audio", "no"}, {"pause", "yes"},
        {"load-scripts", "no"}, {"cache", argc == 3 ? "no" : "yes"},
        {"demuxer-readahead-secs", argc == 3 ? "0" : "6"},
        {"demuxer-max-back-bytes", "4MiB"},
    };
    for (size_t i = 0; i < sizeof(opts)/sizeof(opts[0]); i++)
        assert(mpv_set_option_string(player, opts[i][0], opts[i][1]) >= 0);
    assert(mpv_initialize(player) >= 0);
    const char *load[] = {"loadfile", argv[1], NULL};
    assert(mpv_command(player, load) >= 0);
    int64_t end = mpv_get_time_us(player) + 10000000;
    while (mpv_wait_event(player, 0.1)->event_id != MPV_EVENT_PLAYBACK_RESTART)
        assert(mpv_get_time_us(player) < end);
    if (argc == 2) {
        double ahead = 0;
        while (ahead < 2.5) {
            mpv_wait_event(player, 0.01);
            mpv_get_property(player, "demuxer-cache-duration", MPV_FORMAT_DOUBLE, &ahead);
            assert(mpv_get_time_us(player) < end);
        }
    }
    double before, after;
    assert(mpv_get_property(player, "time-pos", MPV_FORMAT_DOUBLE, &before) >= 0);
    assert(mpvx_preview_attach(&p, player) == 0);
    char *stats = mpv_get_property_string(p.player, "mpvx-net-stats");
    assert(stats && strstr(stats, "http-version"));
    if (!strncmp(argv[1], "http:", 5))
        assert(strstr(stats, "\"active\":true") && strstr(stats, "\"http-version\":10"));
    mpv_free(stats);
    mpv_node_list *first = NULL;
    unsigned last = 0;
    for (int i = 0; i < 12; i++) {
        assert(mpvx_preview_get(&p, i % 3) >= 0);
        mpv_node_list *map = p.image.u.list;
        if (i == 0)
            first = map;
        if (i == 3)
            assert(map == first);
        int valid = 0;
        for (int j = 0; j < map->num; j++) {
            if (!strcmp(map->keys[j], "data")) {
                size_t size = map->values[j].u.ba->size;
                assert(size && size <= 256 * 144 * 4);
                unsigned hash = 0;
                unsigned char *pixels = map->values[j].u.ba->data;
                for (size_t k = 0; k < size; k++)
                    hash = 31 * hash + pixels[k];
                assert(hash != last);
                last = hash;
                valid++;
            }
        }
        assert(valid && mpvx_preview_get(&p, i % 3 + 0.1) == 0);
        assert(map == p.image.u.list);
    }
    mpvx_preview_close(&p);
    assert(mpv_get_property(player, "time-pos", MPV_FORMAT_DOUBLE, &after) >= 0);
    assert(before == after);
    mpv_terminate_destroy(player);
}
