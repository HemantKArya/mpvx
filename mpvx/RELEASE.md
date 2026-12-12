# mpvx release candidate

Open **Actions ? mpvx builds ? Run workflow** to publish a version.
Select the branch or tag to build and enter the exact version in
`release_tag`, such as `v0.2.8`. On a branch, the workflow creates a
missing tag at the commit it built. If the tag exists, it must point to that
same commit. When you select a tag directly, leave the field blank or enter
that same tag.

Pushing a tag matching `v*` or `mpvx-*` also publishes a release under that tag.
After all required jobs pass, branch pushes and manual runs assemble the
`release-files` artifact. Tag pushes and manual runs with a version also
publish a GitHub Release with the platform archives, source and `SHA256SUMS`.
Pull requests produce the individual build artifacts for testing. Use a new version for a new release. Published releases
keep their existing assets. Verify downloaded files with
`sha256sum -c SHA256SUMS` in the release directory.

| Platform | CI outputs | Verification |
| --- | --- | --- |
| Linux x64 | CLI and SDK | Playback, preview, network and tunnel tests |
| Windows x64 and ARM64 | GPL and LGPL CLI and SDK | All four builds passed CI. Local playback smoke testing covered x64 GPL under Wine. |
| Android API 26+ | JNI libraries for all four ABIs | CI cross builds and ELF alignment checks. Physical device playback remains to be verified. |
| iOS 15+ | Device and simulator SDKs, XCFrameworks | All three targets and XCFramework assembly passed CI. Physical device playback remains to be verified. |
| macOS | Apple Silicon CLI, app and SDK | Apple Silicon passed CI. |

[CI run with successful Linux, Windows, Android, iOS and Apple Silicon builds](https://github.com/HemantKArya/mpvx/actions/runs/48999861718) ?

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
WireGuard archive into mpvx. Android packages a required shared library
alongside libmpv in each ABI directory. No separate download is needed.

## Mobile

From the repo root, run `bash mpvx/mobile.sh aarch64-linux-android` with
ANDROID_NDK_HOME pointing to NDK r27c or compatible, the matching rustup
target, Go 1.26, CMake, Ninja, NASM, Meson, pkg-config, Jinja2 and jsonschema.
Use an isolated RUNNER_TEMP for each fresh build. Other triples are listed in
.github/workflows/mpvx.yml. The script checks downloaded tarballs against
mpvx/mobile.sha256 and pins libplacebo by commit. iOS needs Xcode. Link
the iOS static libraries with the platform frameworks used by your app and
the dependencies, including C++, zlib, CoreMedia, CoreVideo, VideoToolbox,
AudioToolbox, AVFoundation, Foundation, Security and OpenGLES. The iOS SDK
includes AudioUnit and AVFoundation audio. Set `ao=avfoundation` to select
the sample buffer renderer. Lua scripts run through LuaJIT in interpreter
mode on iOS. Supply a CA file to curl
on iOS. Validate CA handling on Android. Android archives include the JNI
libraries under sdk/jniLibs. Include both libraries for each selected ABI.

## Verification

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

## Duration and seeking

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
