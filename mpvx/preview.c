// SPDX-License-Identifier: LGPL-2.1-or-later
#include <math.h>
#include <sys/stat.h>
#include <libavformat/avformat.h>
#include <libswscale/swscale.h>
#include "osdep/io.h"
#include "mpv_talloc.h"
#include "player/core.h"
#include "player/command.h"
#include "player/screenshot.h"
#include "input/cmd.h"
#include "misc/node.h"
#include "misc/path_utils.h"
#include "common/av_common.h"
#include "demux/demux.h"
#include "demux/packet.h"
#include "demux/stheader.h"
#include "stream/stream_curl.h"
#include "misc/thread_tools.h"
#include "osdep/timer.h"

// Route every remote open through the same curl context, including segments.
// The snapshot owns no pointers into the active demuxer's queues.
static int interrupted(void *opaque)
{
    struct demuxer *d = opaque;
    return mp_cancel_test(d->cancel) || mp_time_ns() >= d->preview_budget->deadline;
}

static int preview_open(AVFormatContext *fmt, AVIOContext **pb, const char *url,
                        int flags, AVDictionary **opts)
{
    struct demuxer *d = fmt->opaque;
    if (!url || interrupted(d) || ++d->preview_budget->opens > 10 ||
        (!bstr_case_startswith(bstr0(url), bstr0("https://")) &&
         !bstr_case_startswith(bstr0(url), bstr0("http://"))))
        return AVERROR_EXIT;
    void *cookie = NULL;
    return mp_curl_avio_open(d, pb, &cookie, url, flags, opts, "http,https", NULL);
}

static int preview_close(AVFormatContext *fmt, AVIOContext *pb)
{
    mp_curl_avio_close(pb, pb->opaque);
    return 0;
}

static int indexed_keyframe(const char *path, int index, double seconds,
                            AVCodecParameters *par, AVPacket *pkt, struct demuxer *d)
{
    struct stat st;
    if (index < 0 || (!d && (stat(path, &st) || !S_ISREG(st.st_mode))))
        return -1;
    AVFormatContext *fmt = avformat_alloc_context();
    if (!fmt)
        return -1;
    if (d) {
        fmt->opaque = d;
        fmt->io_open = preview_open;
        fmt->io_close2 = preview_close;
        fmt->interrupt_callback = (AVIOInterruptCB){interrupted, d};
        fmt->probesize = 256 * 1024;
    }
    AVDictionary *opts = NULL;
    av_dict_set(&opts, "protocol_whitelist", d ? "http,https" : "file", 0);
    av_dict_set(&opts, "format_whitelist", d ?
        "mov,matroska,avi,flv,mpegts,mpeg,asf,ogg,hls,dash" :
        "mov,matroska,avi,flv,mpegts,mpeg,asf,ogg", 0);
    if (d)
        av_dict_set(&opts, "http_persistent", "0", 0);
    int rc = avformat_open_input(&fmt, path, NULL, &opts);
    av_dict_free(&opts);
    if (rc < 0)
        return -1;
    rc = -1;
    if (d && (!strcmp(fmt->iformat->name, "hls") || !strcmp(fmt->iformat->name, "dash")))
        avformat_find_stream_info(fmt, NULL);
    if (index >= fmt->nb_streams)
        goto done;
    AVStream *stream = fmt->streams[index];
    if (stream->codecpar->codec_id != par->codec_id)
        goto done;
    int64_t ts = av_rescale_q((int64_t)(seconds * AV_TIME_BASE),
                              AV_TIME_BASE_Q, stream->time_base);
    if (stream->start_time != AV_NOPTS_VALUE)
        ts = av_sat_add64(ts, stream->start_time);
    if (av_seek_frame(fmt, index, ts, AVSEEK_FLAG_BACKWARD) < 0)
        goto done;
    for (int i = 0; i < 128 && av_read_frame(fmt, pkt) >= 0; i++) {
        if (pkt->stream_index == index && (pkt->flags & AV_PKT_FLAG_KEY)) {
            rc = 0;
            break;
        }
        av_packet_unref(pkt);
    }
done:
    avformat_close_input(&fmt);
    return rc;
}

static bool render(struct mpv_node *result, AVCodecParameters *par, AVPacket *pkt)
{
    const AVCodec *codec = avcodec_find_decoder(par->codec_id);
    if (!codec || pkt->size <= 0 || pkt->size > 16 * 1024 * 1024)
        return false;
    AVCodecContext *dec = avcodec_alloc_context3(codec);
    AVFrame *frame = av_frame_alloc();
    bool ok = false;
    if (!dec || !frame || avcodec_parameters_to_context(dec, par) < 0)
        goto done;
    dec->thread_count = 1;
    dec->max_pixels = 4096 * 2304;
    dec->skip_loop_filter = AVDISCARD_ALL;
    if (avcodec_open2(dec, codec, NULL) < 0 || avcodec_send_packet(dec, pkt) < 0)
        goto done;
    avcodec_send_packet(dec, NULL);
    if (avcodec_receive_frame(dec, frame) < 0 || frame->width <= 0 || frame->height <= 0)
        goto done;
    double scale = fmin(1, fmin(256.0 / frame->width, 144.0 / frame->height));
    int w = MPMAX(1, (int)(frame->width * scale));
    int h = MPMAX(1, (int)(frame->height * scale));
    struct SwsContext *sws = sws_getContext(frame->width, frame->height, frame->format,
        w, h, AV_PIX_FMT_BGRA, SWS_FAST_BILINEAR, NULL, NULL, NULL);
    if (!sws)
        goto done;
    int stride[4] = {w * 4};
    uint8_t *buf[4] = {talloc_zero_size(NULL, stride[0] * h + 64)};
    int lines = sws_scale(sws, (const uint8_t *const *)frame->data, frame->linesize,
                          0, frame->height, buf, stride);
    sws_freeContext(sws);
    if (lines != h) {
        talloc_free(buf[0]);
        goto done;
    }
    node_init(result, MPV_FORMAT_NODE_MAP, NULL);
    node_map_add_int64(result, "w", w);
    node_map_add_int64(result, "h", h);
    node_map_add_int64(result, "stride", stride[0]);
    node_map_add_string(result, "format", "bgra");
    struct mpv_byte_array *ba = node_map_add(result, "data", MPV_FORMAT_BYTE_ARRAY)->u.ba;
    ba->data = talloc_steal(ba, buf[0]);
    ba->size = stride[0] * h;
    ok = true;
done:
    av_frame_free(&frame);
    avcodec_free_context(&dec);
    return ok;
}

void cmd_seek_preview_image(void *ptr)
{
    struct mp_cmd_ctx *cmd = ptr;
    struct MPContext *mpctx = cmd->mpctx;
    struct track *track = mpctx->current_track[0][STREAM_VIDEO];
    double seconds = cmd->args[0].v.d;
    cmd->success = false;
    if (!track || !track->stream || !isfinite(seconds) || seconds < 0 || seconds > 1e9)
        return;
    struct sh_stream *sh = track->stream;
    AVCodecParameters *par = mp_codec_params_to_av(sh->codec);
    if (!par)
        return;
    int index = sh->ff_index;
    struct demux_packet *dp = demux_preview_keyframe(sh, seconds);
    const char *path = mpctx->stream_open_filename;
    bool remote = path && track->demuxer && track->demuxer->seekable &&
        track->demuxer->duration > 0 &&
        (bstr_case_startswith(bstr0(path), bstr0("http://")) ||
         bstr_case_startswith(bstr0(path), bstr0("https://")));
    struct mp_preview_budget budget = {.deadline = mp_time_ns() + 2500000000LL,
                                       .bytes = 4 * 1024 * 1024};
    struct demuxer request = {.global = mpctx->global, .log = mpctx->log,
        .cancel = cmd->abort->cancel, .preview_budget = &budget,
        .stream_origin = remote ? track->demuxer->stream_origin : 0};
    char *file = !dp && path && !track->is_external && (remote || mp_path_is_absolute(bstr0(path)))
        ? talloc_strdup(NULL, path) : NULL;
    mp_core_unlock(mpctx);
    if (dp) {
        AVPacket pkt = {0};
        mp_set_av_packet(&pkt, dp, NULL);
        cmd->success = render(&cmd->result, par, &pkt);
        talloc_free(dp);
    } else if (file) {
        AVPacket *pkt = av_packet_alloc();
        if (pkt && indexed_keyframe(file, index, seconds, par, pkt, remote ? &request : NULL) == 0)
            cmd->success = render(&cmd->result, par, pkt);
        av_packet_free(&pkt);
    }
    avcodec_parameters_free(&par);
    talloc_free(file);
    mp_core_lock(mpctx);
}
