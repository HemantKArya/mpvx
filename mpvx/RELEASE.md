# Build, test and publish

Build with Meson, Go and cgo. Use `-Dmpvx=true -Dlibcurl=enabled`.
Set `-Dmpvx-target` for a cross build. See the `mpvx builds` workflow for
the toolchain and playback dependencies.

Only version tag pushes, manual runs, and monthly checks for a new upstream
release can start the MPVX platform matrix. The upstream build workflow is
available as a separate manual run.

The workflow keeps the SDK asset layouts and filenames. It builds
Linux x64 and ARM64 CLI, SDK and AppImage packages, Windows x64 and ARM64
GPL and LGPL CLI and SDK packages, Android libraries for four ABIs,
an iOS device and simulator XCFramework, and an Apple Silicon macOS SDK
and app. Windows SDKs include MinGW and MSVC import libraries. Android
ships one `libmpv.so` per ABI with WireGuard embedded. The iOS SDK combines
the WireGuard archive into the static library.

Download `SHA256SUMS` with the desired archives and verify their hashes.
Extract each outer archive into its own directory. Linux and Android
have a nested SDK tarball, macOS has `sdk.tar.gz`, and iOS has
`mpvx-ios.zip`. Windows SDK headers and DLL are at the outer root.
Prexa can stage a candidate with `tool/fetch_mpvx.py --release-dir DIR
--sdk-root NEW_ROOT TARGET`. Set `PREXA_MPVX_SDK_ROOT` to that root for
the app build. Linux and macOS consumers need compatible system
dependencies. iOS consumers link the system frameworks used by the
build, including CoreMedia, CoreVideo, VideoToolbox, AudioToolbox,
AVFoundation, Foundation, Security, OpenGLES, C++ and zlib.

## Upstream updates

The workflow checks for a newer official stable tag on the first day of
each month at 05:17 UTC. To check immediately, select **Run workflow**,
choose a ref, and enable `check_latest_upstream` with both tag inputs
empty. Both checks skip builds when the latest release matches the base.
An explicit `release_tag` takes precedence over the checkbox and publishes
the selected ref. An `upstream_tag` selects a candidate build without publishing.

When a newer release is available, the workflow applies the diff from the revision in `mpvx/upstream-base` to that release and
runs the platform matrix. Use the `upstream_tag` input to test a specific
tag. A patch conflict or failed build stops candidate packaging. Successful
runs upload `release-files` with the tested source tree, its upstream commit,
the port revision and checksums. Retest on devices before pinning it in Prexa.

To reproduce the patch locally, run `bash mpvx/apply-upstream.sh vX.Y.Z`
in a clean disposable checkout. It stages the patched upstream tree.
After reviewing and adopting an upgrade, set `mpvx/upstream-base` to the
tested upstream commit. On the adopted branch, push a new version tag
or run the workflow with an exact `release_tag` to publish it.
