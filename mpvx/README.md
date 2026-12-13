# mpvx for Prexa

[Project overview](../README.md) | [Platform packages and release checks](RELEASE.md) | [Playback measurements](results/README.md)

mpvx is based on upstream mpv commit `55de5f1627`. The CLI and libmpv
use the same curl worker and demuxers. The Rust module schedules retries
and sets rebuffer thresholds in process. FFmpeg parses HLS and DASH and
decodes media.

## Build and check

Use the packages in .github/workflows/mpvx.yml inside a fresh Ubuntu 26.04
build container. Run from the repository root. The dependency script expects
an isolated /tmp and writes /opt/mpvx. Use Rust 1.85+ and Meson 1.3+.

    bash mpvx/deps.sh
    export PKG_CONFIG_PATH=/opt/mpvx/lib/pkgconfig
    meson setup build -Dmpvx=true -Dlibcurl=enabled -Dbuildtype=release -Dtests=true
    ninja -C build
    bash mpvx/check.sh
    ffmpeg -loglevel error -f lavfi -i testsrc2=s=320x180:rate=24 -t 6 -c:v libx264 -g 24 -movflags faststart build/wg.mp4
    LD_LIBRARY_PATH=/opt/mpvx/lib python3 mpvx/test-http3.py
    bash mpvx/package.sh

Linux x64 and ARM64 builds produce CLI and SDK archives plus an AppImage.
Packaging requires curl and squashfs-tools. The AppImage still requires a compatible host ABI.
Set LD_LIBRARY_PATH to the absolute path of the extracted lib directory.
These are development artifacts for compatible systems with the system
dependencies installed. Check ldd, bundle license notices and meet source
distribution obligations before redistribution. Use the SDK headers and
link against libmpv normally. The optional C preview helper is header-only.
For Meson cross builds also pass -Dmpvx-target with the installed rustc
target triple, for example aarch64-linux-android. Supply matching C toolchain
and dependencies. Upstream build jobs do not automatically enable mpvx.

Keep the FFmpeg safety gate in stream/stream_curl.c. Older releases have a
nested I/O cleanup bug. Check curl-enabled and mpvx-net-stats at runtime.
Use mpvx/update.sh manually on a clean git branch to review upstream changes
in a separate integration branch. Resolve conflicts, rerun checks and commit
the result, or use git merge --abort during a merge. Nothing is pushed.

## Starting a network video

Use `--profile=stream-fast` on a slow connection. In libmpv initialize the
handle, run the command below before loadfile, then set any per-title overrides.

    const char *fast[] = {"apply-profile", "stream-fast", NULL};
    int result = mpv_command(player, fast);

The profile sets vd-lavc-threads=2 and demuxer-lavf-fast-start=yes. The latter
skips the MPEG-TS duration tail scan over the network and limits the default
stream analysis window to 250 ms on network TS, HLS and DASH inputs with at
most one program. Playback can start with an unknown duration or miss a
late track. Use the normal profile for archival transport streams and for
high-resolution software decoding on machines that need more threads.
Settings persist on that handle. To return to the original defaults set
demuxer-lavf-fast-start=no and vd-lavc-threads=0. Do not enable initial
cache pause for minimum latency.

For experimental adaptive HLS, set `--hls-adaptive=yes` before loading a
seekable VOD master with multiple video programs. The initial choice favors
the lowest advertised video rate. mpvx uses the demuxer's measured input
rate and buffered seconds, allows 28 percent bandwidth headroom and holds
a switch for ten seconds. A switch reselects the edition and makes an exact
seek to the playhead. Expect a brief pause and possibly another download.
Use hls-bitrate to cap the rate. Manual edition and video selection take
precedence. Leave this off for live content and complex filter graphs.
Use `--dash-adaptive=yes` for seekable DASH VOD with a single video angle,
aligned segments and multiple same-codec video representations. The DASH
demuxer exposes tracks instead of HLS programs. mpvx switches only the video
track and seeks to the current time. The same bitrate cap, timing and manual
selection rules apply. FFmpeg does not reliably preserve adaptation-set
identity. Leave this off for multicamera, HDR/SDR mixes, live or DRM content.
These switches can briefly interrupt playback. Both options default to off.

## Embed mpvx in an app

Use the platform SDK from the [artifact list](../README.md#pick-an-artifact).
Link against its libmpv and include `<mpv/client.h>`. Flutter, Rust, Python
and other languages can use their existing libmpv bindings or call the same
C API through FFI. Make sure the bindings load the mpvx library from your
app bundle so the `wireguard-config` option is available.

| Platform | What to ship |
| --- | --- |
| Linux | SDK `libmpv.so.2` and its dependencies. Configure your loader path or RPATH to find the bundled libraries. |
| Windows | SDK `libmpv-2.dll` for the app architecture. Use the SDK import library when linking at build time, or load the DLL through FFI. |
| macOS | Apple Silicon SDK dylib and its dependencies. Make the dylib available to the app at runtime. |
| Android | Put `libmpv.so` in `src/main/jniLibs/<abi>/` for each ABI you ship. Declare the `android.permission.INTERNET` permission. WireGuard is linked into this library. |
| iOS | Link `libmpvx.xcframework` into the app target and include the system frameworks listed in the [release guide](RELEASE.md#mobile). For FFI, resolve the statically linked libmpv symbols from the app process. |

Apps that draw the video themselves should use the libmpv render API
described in [render.h](../include/mpv/render.h) and configure rendering
before loading media. The example below uses the normal player output and
shows how to connect and load a direct media URL.

```c
#include <mpv/client.h>

// On success the caller owns *out and must call mpv_terminate_destroy().
int open_media(const char *url, const char *profile_path, mpv_handle **out)
{
    *out = NULL;
    mpv_handle *player = mpv_create();
    if (!player)
        return MPV_ERROR_NOMEM;

    int rc = mpv_set_option_string(player, "config", "no");
    if (rc >= 0 && profile_path && profile_path[0])
        rc = mpv_set_option_string(player, "wireguard-config", profile_path);
    if (rc >= 0)
        rc = mpv_initialize(player);
    if (rc >= 0) {
        const char *args[] = {"loadfile", url, NULL};
        rc = mpv_command(player, args);
    }
    if (rc < 0) {
        mpv_terminate_destroy(player);
        return rc;
    }

    *out = player;
    return 0;
}
```

## Embedded WireGuard

Pass the absolute path to an app-private WireGuard profile and keep its
private key out of logs. Pass `NULL` to use ordinary networking. Call this
off the UI thread. A successful return means libmpv accepted the load
command. Wait for `MPV_EVENT_FILE_LOADED` to report the file as loaded and
check `MPV_EVENT_END_FILE` for playback errors. Use `mpv_error_string` for
libmpv error codes. Observe `duration` and `time-pos` as `MPV_FORMAT_DOUBLE`
and `seekable` as `MPV_FORMAT_FLAG` to drive the seek bar. Seek using the
`seek` command with seconds and the `absolute` flag when seekable. If
duration is unavailable, display elapsed time until metadata arrives.

For a CLI check with the same profile and URL, run

```sh
mpv --no-config --wireguard-config=/absolute/path/client.conf "https://example.org/video.mp4"
```

### Profile and routing

The profile needs one [Interface] with PrivateKey, IPv4 Address in CIDR
notation and IPv4 DNS, then one [Peer] with PublicKey, numeric Endpoint
and AllowedIPs including 0.0.0.0/0. MTU is 1280 and PersistentKeepalive
is 25. Omit both or specify those exact values. Unsupported fields cause
initialization to fail. Startup does not establish peer reachability.

The player owns the tunnel until shutdown. Recreate the player to change
profiles. On Linux the shared library stays mapped after dlclose because
the Go runtime retains background threads. The built-in wireguard-go stack uses an authenticated loopback SOCKS bridge for curl, including DNS
and nested HTTP requests. It takes precedence over http-proxy and NO_PROXY.
The original media URL and byte-range requests stay intact. Servers must
support seeking and supply usable metadata. Live streams may lack a duration.

Only IPv4 TCP via curl is covered, with up to 32 connections. External
programs such as yt-dlp and other network stacks are outside this route.
Use OS VPN controls for device-wide coverage. If the mobile build needs a CA bundle, supply its app-private path via
`tls-ca-file` before playback. Avoid concurrent players sharing the same peer key because
WireGuard can move the peer endpoint between them.

## Platform builds

Use the [mpvx builds workflow](../.github/workflows/mpvx.yml) for the full
platform matrix. The [release guide](RELEASE.md) lists artifact names,
requirements, and validation status.

- **Android:** Run `bash mpvx/mobile.sh <target>` on Linux with the Android
  NDK and matching rustup target. The targets are `aarch64-linux-android`,
  `armv7-linux-androideabi`, `i686-linux-android`, and `x86_64-linux-android`.
  The archive contains `sdk/jniLibs/<abi>/libmpv.so`, with embedded WireGuard
  and C headers.
- **iOS:** Run the same script on macOS with Xcode for
  `aarch64-apple-ios`, `aarch64-apple-ios-sim`, or `x86_64-apple-ios`.
  The workflow combines the simulator slices and packages the device and
  simulator libraries in XCFrameworks. The SDK enables AudioUnit,
  AVFoundation, and Lua scripting in interpreter mode.
- **Windows:** The workflow uses `ci/build-mingw64-full.sh` in an FFmpeg-Builds
  container for x64 and ARM64, with separate GPL and LGPL outputs.
  `mpvx/windows.sh` is a smaller local x64 smoke build that expects a
  matching FFmpeg source checkout at `/tmp/ff`. It outputs `mpv.exe`,
  `mpv.com`, and `libmpv-2.dll` under `/tmp/win`.
- **macOS:** CI packages the Apple Silicon app, CLI, and SDK. The iOS
  simulator targets are part of the separate iOS build.

## Playback

Set options before loadfile with mpv_set_option_string, omitting the leading
dashes. For more buffering on intermittent connections, use

    --cache=yes --cache-on-disk=no --cache-pause-initial=yes
    --cache-pause-wait=1 --cache-adaptive-rebuffer=yes
    --demuxer-max-bytes=48MiB --demuxer-max-back-bytes=16MiB
    --curl-buffer-size=512KiB --curl-connect-timeout=8 --curl-stall-timeout=15

Tune per bitrate and device. Packet limits exclude decoder surfaces, filters,
audio, OS buffers and per-transfer curl allocations. Repeated underruns within
30 seconds raise the resume threshold up to six seconds. Seeking resets it.
The HTTP ring keeps consumed bytes until overwritten. Seeks within the ring
reuse those bytes without reconnecting or allocating a second buffer.
Read demuxer-cache-state as MPV_FORMAT_NODE. Draw each seekable-ranges entry
separately. seekable-ahead and seekable-behind give seconds within the range
containing the playhead, absent when unknown. A cached seek may still need
keyframes, track data or decoder work. cache-duration alone is insufficient.

For a direct endless MPEG-TS endpoint only, try --curl-live-reconnect=yes.
It opens a fresh stream after EOF or a transient failure. Expect discontinuities
and possible repeats. Leave off for VOD, radio metadata and playlists. Nested
segments never use live restart. Seekable retries resume at the first missing
byte. Retry budgets reset after 64 KiB of progress. HTTP 408, 429, 500, 502,
503 and 504 are retryable. Retry-After above ten seconds stops the retry.
No automatic credential refresh or playlist recreation is attempted.

Set --http-proxy=socks5h://127.0.0.1:1080 for proxy-side DNS or use an HTTP
proxy. Set --curl-interface=if!tun0 on Linux to bind curl sockets to an
existing tunnel when the OS allows it. These options keep the original
media URL. They do not create a VPN or enforce system-wide routing.
OS DNS, HTTP proxy exclusions, scripts and non-curl protocols can take other
routes. Use OS-level VPN controls for mandatory routing. Keep TLS checks on.
Poll mpvx-net-stats as a JSON string. active means an open curl stream,
http-version is the last opened version (10/11/20/30 or 0), and retries
counts scheduled attempts across the lifetime of this player.

## HTTP cache and mobile transport

Set `--curl-spool-size=64MiB` to retain complete 64 KiB blocks for seekable
HTTP responses without explicit byte bounds. The limit applies per stream,
up to 1 GiB. The default is zero. The file is unlinked after opening. If the
platform denies this or there is no cache directory (including --no-config),
playback continues in RAM. CRC failures fall back to a fresh range request.
Avoid combining this with cache-on-disk on storage-constrained devices.
Use `--curl-http-version=3` to attempt HTTP/3 for direct HTTPS with TCP
fallback. Use `3only` for diagnostics on an HTTP/3 endpoint. Explicit
proxies and the embedded TCP-only WireGuard route use normal TCP negotiation
in mode 3. Check `mpvx-net-stats` for 30 to verify actual HTTP/3.
Linux CI tests a certificate-verified local HTTP/3-only origin. Mobile
builds use OpenSSL QUIC, nghttp3 and nghttp2. Windows and macOS depend on
the features of the linked libcurl.

## Rust extensions

Install Cargo alongside rustc. The locked mpvx/rust crate is statically
linked. It handles SIMD correlation in scaletempo2, EBML variable integers,
EDL lengths, IPTV playlist titles and URI checks, Netscape cookie columns, JSON IPC validation
and subtitle regex matching. Unsupported Rust regex syntax falls back to
POSIX where available. Windows logs an invalid pattern and skips it. Existing mpv options and output formats are unchanged.

In M3U playlists, commas inside double-quoted `#EXTINF` attributes are
preserved. The first comma outside quotes starts the channel title.
HLS and DASH media segments still use FFmpeg's demuxers.

## Scrub previews

Use the active player with a selected video track. On a worker, call
`mpv_command_ret` with `{"seek-preview-image", "12.5", NULL}` and an output
node. On success the map contains w, h, stride, format (bgra) and data.
Release the node with mpv_free_node_contents. No playback seek, second
player or thumbnail files are needed. Cached frames require no new requests.

The C helper replaces the old open-by-URL API. Zero-initialize
`mpvx_preview p = {0}`, call `mpvx_preview_attach(&p, player)`, then
`mpvx_preview_get(&p, seconds)`. Read p.image only after success. It is
borrowed until the next request. Call `mpvx_preview_close(&p)` on file or
video track changes and before destroying the player. This releases only
the eight cached frames (up to 1.125 MiB of pixels). Serialize requests and
coalesce pointer events.

The result is an approximate keyframe, up to 256 by 144. A miss can briefly
allocate a software decoder and source-sized frame. Inputs over 4096 x 2304
pixels, unsupported codecs and unavailable keyframes can return an error.
For local absolute paths the fallback reads a regular file using FFmpeg.
For seekable HTTP(S) VOD with a known duration, cache misses use the player
curl route to fetch the index or segments, including clear HLS and DASH.
The budget per request is 4 MiB of accepted body data, ten opens and a
2.5-second network deadline. Prefer provider storyboards if available.
Live, encrypted, non-seekable or oversized inputs may yield no thumbnail.
