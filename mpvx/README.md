# mpvx for Prexa

[Project overview](../README.md) ? [Platform packages and release checks](RELEASE.md) ? [Playback measurements](results/README.md)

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
    bash mpvx/package.sh

The two Linux x86_64 archives in dist contain the CLI and the SDK separately.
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

## Embedded WireGuard

### Embed mpvx in an app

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
| Android | Put both `libmpv.so` and `libmpvxwg.so` in `src/main/jniLibs/<abi>/` for each ABI you ship. Declare the `android.permission.INTERNET` permission. Loading libmpv also loads its WireGuard dependency. |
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
  The archive contains `sdk/jniLibs/<abi>/libmpv.so`, the required
  `libmpvxwg.so`, and C headers.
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

## Scrub previews

On a dedicated worker, zero-initialize mpvx_preview, call mpvx_preview_open
once per seekable video and call mpvx_preview_get with seconds. Use the same
proxy, headers and credentials on a separate, uninitialized mpv_create handle
passed to open, or NULL for defaults. Never pass the playback handle. Read
p.image as a borrowed screenshot-raw map with w, h, stride and RGBA data.
Copy pixels before the next call if needed. Always call mpvx_preview_close,
including after open or seek failure. Serialize all calls and coalesce queued
pointer events to the latest position on the caller side.

This is approximate keyframe seeking in half-second buckets. Only the last
image is retained. The second player uses its own decoder and may open more
network connections. Avoid previews for unseekable live feeds, constrained
devices or providers limiting concurrent sessions. No disk thumbnail index.
