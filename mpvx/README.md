# MPVX

This branch starts from the official mpv v0.42.0 release. It adds two
features, enabled together by passing `-Dmpvx=true -Dlibcurl=enabled` to Meson.
The public libmpv ABI and normal playback defaults come from upstream mpv.

## Android embedding

Android SDKs export `mpv_lavc_set_java_vm` from `libmpv.so`. Call it with the
process JavaVM pointer before playback to enable Android Surface rendering and
MediaCodec. Media Kit calls it through its Android helper. FFmpeg is linked
into `libmpv.so`, so apps can package that library with their JNI helper.
The Android build checks this export in the stripped library for each ABI.

## Scrub previews

From a worker, call `mpv_command_ret` on the active handle with
`{"seek-preview-image", "12.5", NULL}`. On success the returned node map has
`w`, `h`, `stride`, `format` (BGRA), and `data` (a byte array). Free the node
with `mpv_free_node_contents`. Alternatively include `<mpv/preview.h>` and use
`mpvx_preview_attach`, `mpvx_preview_get`, and `mpvx_preview_close`. Serialize
calls and clear any application cache on media or video track changes.

The command first takes a buffered keyframe from the active demuxer. A
miss can read an absolute local file or use the player's curl route for
seekable HTTP(S) VOD, including clear HLS and DASH. Remote requests have a
4 MiB body budget, a 2.5-second network deadline, and at most ten opens.
The image is an approximate keyframe up to 256x144. The command uses a
temporary software decoder and needs no second player or thumbnail file.
Unseekable streams, DRM, or a budget miss can return no image. Prexa can
prefer provider storyboards where available.

## Embedded WireGuard

Before `mpv_initialize`, set `wireguard-config` to the absolute path of
an app-private profile. In the CLI use `--wireguard-config=/path/profile.conf`.
Without a profile, mpv uses its normal networking. Recreate the handle
to switch profiles.

The player embeds wireguard-go and owns the tunnel for its lifetime.
Its curl transport uses the tunnel's authenticated local SOCKS endpoint
for HTTP(S), DNS and nested playlist requests. Coverage is IPv4 TCP.
External downloaders, UDP media, QUIC and other application traffic
are outside the tunnel. libmpv callers still need to observe `duration`,
`seekable` and `time-pos` as with upstream.

Use one IPv4 interface address in CIDR notation, IPv4 DNS, and one peer
with a numeric endpoint and `AllowedIPs` including `0.0.0.0/0`. MTU and
keepalive, when present, must be 1280 and 25 respectively. Keep private
keys out of logs. Successful initialization only confirms local setup.
