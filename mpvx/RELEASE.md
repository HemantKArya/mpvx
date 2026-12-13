# Build and publish mpvx

## Prepare a candidate

In GitHub Actions open **mpvx builds** and choose **Run workflow**.
Select the branch and leave `release_tag` empty. This builds the platform
matrix and assembles `release-files` without publishing. Pushes to main,
master and prexa also build candidates. Pull requests run the build jobs only.

Check `COMMIT` against the intended source revision. Test the candidate on
the target devices. This branch changes Android packaging and the preview
helper API. Rebuild consumers that include `mpv/preview.h`. Keep v0.3.0
SDKs separate when testing an upgrade.

## Publish

Run the workflow on the tested commit with a new `release_tag` such as
`v0.4.0`, or push a tag matching `v*` or `mpvx-*`. Selecting a tag in
the manual workflow also publishes it. An explicit input must match the
selected tag. A missing tag is created at the built commit. Existing tags
must point to that commit. The workflow creates a new release and does
not overwrite a published version.

The publication run rebuilds the binaries. Use the final release checksums
when pinning SDKs in Prexa or another app. The release includes source,
the commit ID, integration and release guides, and SHA-256 checksums.
If a required job fails, the release job is skipped.

## Install a release

Download `SHA256SUMS` and the desired archives from the same trusted release.
With GNU coreutils run `sha256sum --ignore-missing -c SHA256SUMS` in the
download directory and confirm each chosen archive is listed as OK. On
Windows compare `Get-FileHash .\mpvx-win64-gpl-sdk.tar.gz` with its entry.
Extract each outer archive into its own directory with `tar -xzf FILE`.
For nested packages extract the listed inner file there as well.

| Release archive | Where to find the runtime or SDK |
| --- | --- |
| `mpvx-win64-gpl-sdk.tar.gz` | Root contains `libmpv-2.dll`, MinGW import library, `mpv.lib`, `mpv.def` and `include/mpv`. Substitute `winarm64`, `lgpl` or `cli` as needed. |
| `mpvx-linux-sdk.tar.gz` or `mpvx-linux-arm64-sdk.tar.gz` | Extract the inner SDK tarball for `sdk/lib` and `sdk/include`. Replace `sdk` with `cli` or `appimage` for standalone use. |
| `mpvx-<Android target triple>.tar.gz` | Extract the inner tarball of the same name into a separate directory for `sdk/jniLibs/<abi>/libmpv.so`. Ship one per ABI. |
| `mpvx-ios-frameworks.tar.gz` | Unzip `mpvx-ios.zip` to get `frameworks/libmpvx.xcframework`. |
| `mpvx-macos-15.tar.gz` | Extract `sdk.tar.gz` or `cli.tar.gz` for Apple Silicon. |

See the [embedding guide](https://github.com/HemantKArya/mpvx/blob/main/mpvx/README.md#embed-mpvx-in-an-app)
for libmpv initialization and playback. The matching guide is also included
as `README.md` in the release. Prexa can install the extracted `release-files`
artifact with `tool/fetch_mpvx.py --release-dir DIR --sdk-root NEW_ROOT TARGET`.
Set `PREXA_MPVX_SDK_ROOT` to that root before building the app.

## Verification scope

Linux x64 tests exercised local MP4, HLS, DASH, HTTP/3, proxy recovery and
preview requests. Windows x64 was built and exercised through Prexa.
The other targets require verification with the current workflow and real
devices. Earlier releases do not establish compatibility with this revision.
Confirm video rendering, audio, HTTPS trust, duration, scrubbing and resume
after a network interruption on each intended platform before distribution.
The automated null-output tests cannot detect a black GPU surface.

The Windows CI build includes Lua. The smaller local x64 smoke build uses
`mpvx/windows.sh` without Lua. Desktop SDKs may require system
dependencies. Check the dependency notices and corresponding source for
the flavor you distribute, and verify signing and playback on the target
device before shipping.

## macOS desktop build

The workflow builds the macOS desktop app, CLI, and SDK on Apple Silicon.
It installs Meson in a Python virtual environment and uses Homebrew for
the desktop libraries. The x86_64 iOS simulator slice is built separately
and remains part of the iOS XCFramework.

## WireGuard artifacts

Build with Go 1.26 and cgo. Linux, Windows, macOS and iOS link the
WireGuard archive into mpvx. Android links the Go PIC objects directly
into libmpv.so for each ABI. No separate download is needed.

## Mobile

From the repo root, run `bash mpvx/mobile.sh aarch64-linux-android` with
ANDROID_NDK_HOME pointing to NDK r27c or compatible, the matching rustup
target, Go 1.26, CMake, Ninja, NASM, Meson, pkg-config, Jinja2 and jsonschema.
Use an isolated RUNNER_TEMP for each fresh build. Other triples are listed in
.github/workflows/mpvx.yml. The script checks downloaded tarballs against
mpvx/mobile.sha256 and pins libplacebo by commit. iOS needs Xcode and the
Rust `llvm-tools` component (`rustup component add llvm-tools`). Link
the iOS static libraries with the platform frameworks used by your app and
the dependencies, including C++, zlib, CoreMedia, CoreVideo, VideoToolbox,
AudioToolbox, AVFoundation, Foundation, Security and OpenGLES. The iOS SDK
includes AudioUnit and AVFoundation audio. Set `ao=avfoundation` to select
the sample buffer renderer. Lua scripts run through LuaJIT in interpreter
mode on iOS. Supply a CA file to curl
on iOS. Validate CA handling on Android. Android archives include the JNI
libraries under sdk/jniLibs. Include libmpv.so for each selected ABI.

## Reproduce playback checks

Run `bash mpvx/check.sh` in the Linux build environment. Also run
`python3 mpvx/test-hls.py --dash --slowdown` to exercise a bandwidth drop.
The test origin sends 135000 bytes/s per request, then 32000 after seven
seconds. The player switched from 250 to 550 and back to 250 kbps and
reached the final second. The test checks the 640x360 video output and
audio timestamp errors. It does not cover arbitrary MPDs or live switching.

In mpvx/tunnel run `go test -race -timeout 45s .`. Set MPVX_PLAYER and
MPVX_FIXTURE to absolute paths to exercise real mpv playback inside the
two-peer test. The Linux run decoded 15 frames with NO_PROXY set to *.
Peer tests use a private local test network. External VPN service quality,
roaming and device suspend/resume have not been tested.

Run `python3 mpvx/test-live.py` with the player's shared library path set.
The default public feeds are DW and Unified Streaming. Override with
newline-separated MPVX_LIVE_URLS. The Linux run used --profile=stream-fast
and --hls-bitrate=min. Both streams reached 599 seconds of a 600-second
run with audio and video, no reported audio PTS errors, no curl retries and
no gaps over one second in the reported playback timestamps. A separate
NASA playlist returned 404 for the child playlists. The public feeds may
change. This checks demux and decode with null outputs. It cannot detect a
black GPU surface or prove continuity during a real network outage.

## Historical duration and seeking checks

Twelve external hosts were probed with direct playback and a remote
WireGuard peer. No peer handshake completed, so none of the remote tunnel
runs can be used to judge playback. Direct playback reported seekable VOD
for Mux HLS (10:34), Akamai DASH (10:34), Unified Streaming HLS (12:14),
W3C MP4 (0:52), W3Schools MP4 (0:10) and MDN MP4 (0:05). The other six
failed or timed out. A downloaded W3C trailer served from a controlled HTTP
origin with byte ranges returned the same 52-second duration and 26-second
midpoint directly and across a local WireGuard peer.

A fresh Cloudflare WARP profile also passed playback in Debian WSL using
the packaged Linux mpvx binary. The W3C MP4 reported 0:52 and sought to
0:26. Mux HLS reported 10:34 and sought to 5:17. Both were seekable and
matched direct playback. The same WARP profile received no handshake
replies from sit-server on UDP ports 2408, 443, 500 and 1701.

For a fixed timeline use duration and seekable. Do not use the end of
demuxer-cache-state.seekable-ranges or cache-duration as total duration.
If duration is unknown, display elapsed time until metadata arrives. Disable
stream-fast for finite MPEG-TS when duration matters. Check HTTP 206 and
Content-Range on range requests, playlist end markers and MPD type when a
proxy changes seekability. The player cannot infer a reliable total from
an open-ended response. The Android x86 build disables FFmpeg assembly
because the 32-bit objects otherwise contain absolute relocations.
