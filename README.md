# mpv-iina-avs

A media-stack build repository for macOS, focused on producing a reproducible patched FFmpeg + libmpv dependency set for IINA / mpv with AVS / AVS+ / AVS2 / AVS3 support. Supports both Apple Silicon (arm64) and Intel (x86-64) targets.

This repository maintains its own patch stack. The current approach is:

Disclaimer: Portions of the decoder source code were obtained from publicly available sources and are included solely for research and educational purposes. They are not licensed for commercial use. If you believe any content infringes your rights, please contact me and I will remove it promptly.
AV3A demuxer/parser/container handling draws from [openharmony/third_party_ffmpeg](https://github.com/openharmony/third_party_ffmpeg).

- maintain a vendored `FFmpeg 9.0.2` base patch adapted from the original `maliwen2015/ffmpeg_cavs_dra` source patch
- vendor only the additional fixes that are actually needed here under `tools/patches`
- produce two separate outputs:
  - a dylib bundle for IINA / `libmpv`
  - a relocatable FFmpeg CLI bundle for decoder and filter validation (`ffmpeg` / `ffprobe` / `ffplay`)

## Repository layout

- `README.md`
  - repository overview and build notes
- `tools/common.sh`
  - shared environment defaults, paths, and helper functions
- `tools/build_libplacebo_macos.sh`
  - builds the pinned libplacebo used by both FFmpeg and mpv
- `tools/build_ffmpeg_prefix_macos.sh`
  - fetches and patches FFmpeg / `davs2-10bit`, then builds the FFmpeg prefix
- `tools/package_ffmpeg_cli_bundle_macos.sh`
  - packages a directly testable FFmpeg CLI bundle
- `tools/build_mpv_macos.sh`
  - builds mpv / `libmpv` against the patched FFmpeg prefix
  - applies local `tools/patches/mpv/*.patch` compatibility fixes before configuring mpv
- `tools/package_iina_bundle_macos.sh`
  - packages the `libmpv` + FFmpeg dylib set for IINA
- `tools/build_all_macos.sh`
  - runs the full FFmpeg, CLI bundle, mpv, and IINA bundle flow
- `tools/sync_bundle_to_iina.sh`
  - syncs the generated dylibs into a local IINA checkout for validation
- `tools/package_macho_bundle.rb`
  - handles Mach-O CLI bundling: binary copy, dependency collection, install-name rewriting, and re-signing
- `tools/collect_dylibs.rb`
  - collects the `libmpv` dependency set into an IINA-friendly dylib bundle
- `tools/patches/davs2-10bit/*.patch`
  - vendored `davs2-10bit` patches maintained in this repository, including Apple Silicon AArch64 NEON optimizations for 10-bit decode hot paths and x86-64 assembly/intrinsic build fixes
- `tools/patches/ffmpeg/*.patch`
  - vendored FFmpeg patch stack maintained in this repository for `FFmpeg 9.0.2`
- `tools/patches/mpv/*.patch`
  - vendored mpv compatibility patches maintained in this repository for the selected FFmpeg / mpv combination
  - vendored FFmpeg-side patches maintained in this repository
- `tools/validate_media_stack_macos.sh`
  - validates packaged CLI versions/architecture, custom decoder registration,
    a video/audio round trip, and SVT-AV1 AVIF encoding before publication
- `tests/libmpv_gpu_next_macos.c`
  - an optional macOS GPU smoke test: renders a real file with the libmpv
    `gpu-next` backend and saves PNG, JXL, and AVIF screenshots
- `tests/libmpv_icc_macos.c`
  - compares file and Render API ICC output, profile precedence, live profile
    replacement/clearing, invalid profiles, and HDR-to-SDR transitions
- `tests/package_macho_bundle_macos.sh`
  - checks SDL3 runtime dependency collection, missing dependencies, transitive
    dylibs, and relocation using standalone Mach-O fixtures

## Build flow

### 1. Build the FFmpeg prefix

Run:

```bash
./tools/build_libplacebo_macos.sh
./tools/build_ffmpeg_prefix_macos.sh
```

The first step builds libplacebo 7.387.0 into its own prefix. This also supplies
mpv 0.42's required version on Intel, where the pinned Homebrew snapshot still
provides libplacebo 7.360.1. Both FFmpeg and mpv use the new prefix through
`PKG_CONFIG_PATH`.

This script:

- downloads and extracts `ffmpeg-9.0.2`
- fetches and builds static `uavs3d`
- fetches the pinned `Sourcecodeforplayer` ref (see `AV3A_GIT_URL` / `AV3A_GIT_REF`), applies the vendored AV3A decoder SDK patches, then builds the static AV3A decoder + binaural renderer
- fetches and builds static `davs2-10bit` when `LICENSE_FLAVOR=gpl`
- applies the vendored local patches
- applies the vendored local FFmpeg patch stack, including the locally maintained AVS / AVS+ / DRA base patch derived from `maliwen2015/ffmpeg_cavs_dra`
- installs a shared-library FFmpeg prefix for later mpv / IINA builds

Default outputs:

- FFmpeg prefix: `.work/ffmpeg-prefix`
- source cache: `.work/src`

### 2. Package the FFmpeg CLI bundle

Run:

```bash
./tools/package_ffmpeg_cli_bundle_macos.sh
```

This bundle is meant for direct FFmpeg behavior testing without rebuilding IINA each time. It contains:

- `ffmpeg`
- `ffprobe`
- `ffplay`
- all required FFmpeg dylibs for those executables

The packaging step also:

- preserves the versioned dylib naming / symlink behavior required by the Mach-O dependency chain
- rewrites `install_name` entries so the bundle is relocatable
- re-signs modified Mach-O binaries so macOS does not immediately kill them
- includes SDL3 when SDL2 is provided by `sdl2-compat`, including its runtime
  dependencies, and checks that packaged `ffplay` starts successfully
- writes a dependency manifest for troubleshooting

Default output location:

- zip files: `artifacts`
- manifest: `artifacts/ffmpeg-cli-bundle-manifest.txt`

Note: `ffplay` includes its SDL libraries; windowed playback still requires a
graphical macOS session. Validation also exercises playback with SDL's dummy
audio and video drivers.

### 3. Build mpv / libmpv

Run:

```bash
./tools/build_mpv_macos.sh
```

This script links mpv against the patched FFmpeg prefix from the previous step and installs it into a separate mpv prefix.
It also applies the local mpv patch stack on top of `mpv v0.42.0`, including a vendored `libmpv` `gpu-next` backend patch derived from [mpv-player/mpv#16818](https://github.com/mpv-player/mpv/pull/16818) for Dolby Vision Profile 5 experiments in IINA.

Default output:

- mpv prefix: `.work/mpv-prefix`

### 4. Package the IINA dylib bundle

Run:

```bash
./tools/package_iina_bundle_macos.sh
```

This bundle targets IINA's `deps/lib` directory and mainly contains:

- `libmpv`
- FFmpeg dylibs
- additional runtime dylibs needed by `libmpv`
- matching FFmpeg and patched libmpv public headers under `include/`
- `bundle.json` recording the versions, architecture, and dylib inventory

IINA must compile and run against this same bundle. The sync helper validates
the FFmpeg 9 ABI and dependency closure, copies the matching headers and libraries,
and updates the Xcode project to use the actual library filenames. It does not
create aliases between different FFmpeg ABI versions.

Default output location:

- zip files: `artifacts`
- manifest: `artifacts/iina-bundle-manifest.txt`

### 5. Run the full pipeline

Run:

```bash
./tools/build_all_macos.sh
```

Execution order:

1. `build_libplacebo_macos.sh`
2. `build_ffmpeg_prefix_macos.sh`
3. `package_ffmpeg_cli_bundle_macos.sh`
4. `build_mpv_macos.sh`
5. `package_iina_bundle_macos.sh`
6. `validate_media_stack_macos.sh`

### Building for x86-64 (Intel)

To build for Intel x86-64 instead of Apple Silicon arm64, set the `TARGET_ARCH` environment variable:

```bash
TARGET_ARCH=x86_64 ./tools/build_all_macos.sh
```

This will:
- cross-compile using `-arch x86_64` flags (works on both arm64 and x86-64 hosts)
- apply the x86-64 davs2 assembly/intrinsic patches instead of the arm64 NEON patches
- enable x86 SSE/AVX2 SIMD acceleration for davs2 decoding
- require `nasm` to be installed (`brew install nasm`)
- produce x86-64 dylib bundles with appropriate artifact naming

The x86-64 build uses the same FFmpeg and mpv patch stacks as arm64. The davs2 decoder gets SSE128 10-bit acceleration with AVX2 IDCT/IDWT and luma/chroma motion-compensation interpolation. AVX and AVX2 translation units are compiled separately and selected through runtime CPU detection; generic objects retain the existing SSE4.x baseline. The scalar motion-compensation fallback remains available when AVX2 is disabled or unavailable.

For local cross-compilation from arm64, ensure Homebrew packages installed under `/usr/local` (x86_64) are available — the build script uses `-arch x86_64` and expects x86_64 libraries in the standard Homebrew prefix.

## Automatic downmix peak protection

The custom libmpv provides `audio-limit-downmix=yes`. It applies a linked
look-ahead limiter only when known-layout surround PCM is actually converted to
mono or stereo. Mixing stays in floating point until after limiting, including
when the output device needs integer samples. The limiter has a 0.95 ceiling,
no automatic makeup gain, and compensates its look-ahead delay. Stereo inputs,
multichannel outputs and passthrough retain their existing path.

Explicit `audio-normalize-downmix=yes` retains mpv's fixed normalized matrix
instead. IINA enables the limiter and removes its former injected normalization
default. Bundles include `audio_limit_downmix: true` in `bundle.json`; packaging
checks for the option in libmpv before declaring this capability. Rebuild the
media bundle before building the matching IINA change.

## Patch stack

### Base patch

- `tools/patches/ffmpeg/0001-libcavs-add-avs-avsplus-dra-base.patch`
  - original source: `https://github.com/maliwen2015/ffmpeg_cavs_dra`
  - purpose: vendors the base AVS / AVS+ / DRA enablement patch stack directly in this repository
  - note: the patch is adapted and maintained locally for `FFmpeg 9.0.2`, so the build no longer fetches `ffmpeg_cavs_dra.patch` during execution
  - includes the macOS build-compat fixes plus the local AVS+ metadata cleanups needed for current FFmpeg
  - keeps the imported `libcavs` / `libdradec` code path usable on current Apple clang while preserving reliable progressive / interlaced output tagging

### Vendored local patches

- `tools/patches/davs2-10bit/0001-enable-10bit-build-and-propagate-frame-packet-position.patch`
  - enables the 10-bit build path in `davs2-10bit`
  - propagates input packet `pos` through decoder output frames
  - provides the baseline needed for FFmpeg integration instead of stopping at the original 10-bit build restriction

- `tools/patches/davs2-10bit/0002-enable-arm64-neon-detect-and-keep-vectorization.patch`
  - enables the Apple Silicon / `arm64` NEON detection path in `davs2-10bit`
  - keeps the build configuration friendly to compiler vectorization on AArch64
  - establishes the runtime dispatch foundation for the later NEON-specific primitives

- `tools/patches/davs2-10bit/0003-add-aarch64-neon-primitives-for-copy-add-avg.patch`
  - adds initial AArch64 NEON primitives for basic pixel copy / add / average style operations
  - reduces the cost of common low-level pixel movement and blending helpers used during motion compensation

- `tools/patches/davs2-10bit/0004-add-aarch64-neon-mc-interpolation.patch`
  - adds AArch64 NEON implementations for 10-bit luma / chroma interpolation kernels
  - covers the direct horizontal / vertical interpolation paths used by motion compensation

- `tools/patches/davs2-10bit/0005-add-aarch64-neon-mc-ext-primitives.patch`
  - adds AArch64 NEON implementations for the extended motion-compensation interpolation paths
  - accelerates the more expensive two-stage luma / chroma `*_ext` paths that combine horizontal and vertical filtering

- `tools/patches/davs2-10bit/0006-add-aarch64-neon-deblock-luma.patch`
  - adds AArch64 NEON implementations for 10-bit luma deblock filtering
  - covers both horizontal and vertical luma edge filtering paths

- `tools/patches/davs2-10bit/0007-add-aarch64-neon-deblock-chroma.patch`
  - adds AArch64 NEON implementations for 10-bit chroma deblock filtering
  - covers both horizontal and vertical chroma edge filtering paths while preserving bit-exact output

- `tools/patches/davs2-10bit/0008-add-aarch64-neon-intra-basic-10bit.patch`
  - adds AArch64 NEON implementations for the core 10-bit intra prediction modes
  - covers the common `VERT`, `HOR`, `DC`, and `PLANE` prediction paths to reduce reconstruction cost on Apple Silicon

- `tools/patches/davs2-10bit/0009-add-aarch64-neon-intra-bilinear-10bit.patch`
  - adds an AArch64 NEON implementation for the 10-bit bilinear intra prediction path
  - accelerates another frequently used intra reconstruction mode while preserving bit-exact output

- `tools/patches/davs2-10bit/0010-export-sequence-display-color-description.patch`
  - makes `davs2-10bit` parse AVS2 `sequence_display_extension` metadata and export the basic display / color-description fields through its public sequence-header output
  - propagates `sample_range`, `colour_primaries`, `transfer_characteristics`, and `matrix_coefficients` so FFmpeg can tag decoded AVS2 frames correctly

- `tools/patches/davs2-10bit/0011-enable-asm-intrinsics-on-macos.patch`
  - removes the forced `asm="no"` flag in the `davs2-10bit` configure script that blocked all x86 assembly and SIMD intrinsic compilation on macOS
  - allows x86-64 builds to use SSE128 and AVX2 accelerated code paths (SAO, ALF, deblock, intra-pred, IDCT, IDWT, pixel operations)
  - only applied on x86-64 builds; arm64 builds use the NEON patches instead

- `tools/patches/davs2-10bit/0012-x86-build-avx-codepaths-as-dispatch-only.patch`
  - separates AVX and AVX2 translation units and removes global `-mavx`
  - keeps generic objects on the existing SSE4.x baseline for runtime dispatch
  - only applied on x86-64 builds

- `tools/patches/davs2-10bit/0013-x86-10bit-motion-compensation.patch`
  - adds AVX2 10-bit luma/chroma horizontal, vertical and two-stage interpolation
  - enables compiler vectorization only for `common/mc.o`, including Apple Clang's GNU-compatible flag handling
  - retains scalar interpolation on CPUs without AVX2; arm64 keeps its NEON stack

- `tools/patches/davs2-10bit/0014-preprocess-buffered-bitstream-on-eof.patch`
  - removes AVS2 pseudo start-code bits from the buffered bitstream before EOF decoding, matching the normal packet path and preventing tail-frame corruption when the stream ends without a sequence-end code
  - applied on both arm64 and x86-64; preprocessing stays inside the decoder and does not change the media file

- `tools/patches/ffmpeg/0002-libdavs2-export-sequence-display-color-metadata.patch`
  - makes FFmpeg's `libdavs2` wrapper consume the additional AVS2 sequence-display metadata exported by the local `davs2-10bit` patch stack
  - maps AVS2 range / primaries / transfer / matrix values onto FFmpeg `AVCodecContext` and `AVFrame` color fields
  - allows downstream tools such as `ffmpeg`, `ffplay`, `mpv`, and IINA to recognize the basic AVS2 HDR / wide-color signalling correctly
- `tools/patches/av3a-decoder/0001-guard-range-overflow-and-conceal-bad-lc-latents.patch`
  - fixes an AV3A SDK LC-path range decode overflow / runaway latent issue that can produce full-scale clipped PCM on malformed or edge-case streams
  - guards `RangeDecodeProcess()` against 32-bit overflow shifts and conceals invalid LC base latent outliers before dequantization
  - intentionally lives in the decoder SDK patch stack rather than the FFmpeg `libarcdav3a` wrapper, because the decoded PCM is already corrupt before FFmpeg copies it
- `tools/patches/ffmpeg/0003-libarcdav3a-add-av3a-audio-vivid-decoder.patch`
  - adds the ArcVideo `libarcdav3a` AV3A (Audio Vivid) decoder glue
- `tools/patches/ffmpeg/0004-av3a-container-parser-demux.patch`
  - adds AV3A container support (parser, demux/mux wiring, and MP4 tag mapping) for Audio Vivid streams
  - registers AV3A codec IDs, container tags, and MPEG-TS stream type mappings needed for demuxing and raw muxing
  - links against the locally built static AVS3 Audio decoder + binaural renderer (no runtime .so/.dylib dependency; model is embedded via `libavs3_common/model.h`)

- `tools/patches/ffmpeg/0005-av3a-content-probing.patch`
  - fixes AV3A misidentification as MP3 when MPEG-TS program tables arrive late
  - probes consecutive AATF frames without requiring a `.av3a` filename and bounds parser buffering
  - preserves the existing decoder and raw AV3A configuration for MP4 remuxing

- `tools/patches/ffmpeg/0006-av3a-stream-metadata.patch`
  - exposes `av3a_content_type`, `av3a_bed_channels`, `av3a_bed_layout`, `av3a_objects` and `av3a_hoa_order` as stream metadata for MP4, TS and raw AV3A
  - separates bed speakers from audio objects without changing codec channel accounting; a 7.1.4 bed plus four objects retains 16 coded components
  - updates metadata when the configuration changes and removes fields that no longer apply; `ffprobe -show_streams` and library clients receive the same fields after probing or packet reading

- `tools/patches/mpv/0001-vo_libmpv-introduce-gpu-next-render-backend.patch`
  - vendors the current draft of [mpv-player/mpv#16818](https://github.com/mpv-player/mpv/pull/16818) into the local mpv patch stack
  - adds `MPV_RENDER_PARAM_BACKEND="gpu-next"` support to `vo_libmpv`, which is the missing upstream piece needed for IINA to experiment with `gpu-next` on the `libmpv` render API path
  - also carries local follow-up fixes in this repository, including `MPV_RENDER_PARAM_FLIP_Y` handling, `MPV_RENDER_PARAM_ICC_PROFILE` forwarding, mpv scaler / tone-mapping option mapping, and macOS `VideoToolbox` direct rendering / screenshot interop for the `libmpv` OpenGL path
  - reuses imported `VideoToolbox` GL textures across frames on macOS so the `gpu-next` direct-render path avoids per-frame texture churn and the associated CPU overhead
- `tools/patches/mpv/0003-select-avif-encoder-format-and-resolve-scalers.patch`
  - chooses the AVIF pixel format from the configured encoder, so SVT-AV1
    is not given an unsupported 12-bit 4:4:4 format from another AV1 encoder
  - resolves libplacebo's scaler presets, preserving Lanczos and Hermite
    instead of falling back to bilinear
- `tools/patches/mpv/0004-load-display-icc-files-in-libmpv-gpu-next.patch`
  - loads `icc-profile` files in the libmpv gpu-next backend, matching IINA 1.5's
    default display-profile configuration
  - keeps file and Render API profiles separate, gives explicit files priority,
    and supports changing/clearing profiles while playback is paused
  - clears old profiles when a replacement file is missing or invalid

- `tools/patches/mpv/0005-limit-surround-downmix-peaks.patch`
  - adds `audio-limit-downmix` at the actual channel-conversion stage
  - limits after floating-point downmix and before integer conversion
  - uses FFmpeg's limiter and mpv's existing filter draining/reset handling
  - routes playback-speed changes to the mixing resampler only
  - preserves explicit dithering settings at the final sample-format conversion

- `tools/patches/mpv/0006-share-gpu-next-tone-mapping-options.patch`
  - shares mpv 0.42's native gpu-next option definitions with the libmpv backend
  - forwards the tone-mapping constants, HDR mastering clip, and film strength
  - preserves IINA's existing parameter override and invalidates cached paused
    frames before applying live rendering changes
  - the backend selector uses render parameter 23; 21 and 22 belong to upstream
    D3D11. IINA must use the matching headers and rebuilt libmpv together.

### AVS decode and seek fixes

- `tools/patches/ffmpeg/0007-libdavs2-reset-reference-state-on-seek.patch`
  - recreates the native AVS2 decoder on `avcodec_flush_buffers`, clearing DPB/RPS reservations after a seek while preserving decoder parameters
  - keeps EOF draining separate and closes without creating another decoder
  - clears cached packets, frames and headers, restores the original container color tags, and reports decoder recreation failures on subsequent decode calls
- `tools/patches/ffmpeg/0008-libcavs-propagate-output-picture-field-metadata.patch`
  - stores progressive/interlaced and field-order metadata with each reconstructed AVS/AVS+ picture, including reordered and delayed output
  - exposes the metadata through the existing local `cavs_param` output fields

The AArch64 NEON primitives remain enabled on arm64. The decoder retains
upstream DPB lifetime rules:
`i_ref_count == 0` does not make a picture disposable while
`b_refered_by_others` still reserves it for future references.

### AVS regression tests

After building the x86-64 davs2 source tree, run the scalar/AVX2 interpolation
comparison on an AVX2-capable Intel CPU. `DAVS2_SOURCE` must point to the patched
source directory and `WORK_ROOT` to an absolute build directory:

```bash
clang++ -arch x86_64 -std=c++11 -O2 -DHIGH_BIT_DEPTH=1 -DBIT_DEPTH=10 \
  -I"$DAVS2_SOURCE/build/linux" -I"$DAVS2_SOURCE/source" \
  tests/davs2_mc_x86.cc "$DAVS2_SOURCE/build/linux/libdavs2.a" -lpthread \
  -o "$WORK_ROOT/davs2-mc-test"
"$WORK_ROOT/davs2-mc-test"
```

The test compares horizontal, vertical and two-stage luma/chroma interpolation
against scalar output across filter phases, normal block sizes, unaligned
buffers, clipping extremes and scalar tails. It also checks output padding and
SSE fallback dispatch. Exit code `77` means the runtime does not expose AVX2;
this includes Rosetta configurations that cannot execute the comparison.

For seek testing, use a short AVS2 elementary stream (16 to 512 decoded frames,
starting with a sequence header and decodable I picture). Link against the
freshly built FFmpeg prefix:

```bash
PKG_CONFIG_PATH="$FFMPEG_PREFIX/lib/pkgconfig" clang -O2 \
  tests/avs2_seek.c $(PKG_CONFIG_PATH="$FFMPEG_PREFIX/lib/pkgconfig" \
  pkg-config --cflags --libs libavformat libavcodec libavutil) \
  -Wl,-rpath,"$FFMPEG_PREFIX/lib" -o "$WORK_ROOT/avs2-seek-test"
"$WORK_ROOT/avs2-seek-test" /absolute/path/to/short.avs2
```

The test compares every frame's pixel MD5 and color/field metadata across
repeated seeks after EOF, a seek with delayed pictures in flight, and repeated
buffer flushes. Run it with a process timeout to catch decoder hangs.

### Display ICC regression test (macOS)

Run this on a Mac with an OpenGL context, a freshly built IINA bundle, and an HDR
sample. Prepare standard Display P3 and sRGB ICC files using AppKit:

```bash
mkdir -p "$WORK_ROOT/icc-test-results"
swift - "$WORK_ROOT/icc-test-results" <<'SWIFT'
import AppKit
let root = URL(fileURLWithPath: CommandLine.arguments[1])
try NSColorSpace.displayP3.iccProfileData!.write(to: root.appendingPathComponent("display-p3.icc"))
try NSColorSpace.sRGB.iccProfileData!.write(to: root.appendingPathComponent("srgb.icc"))
SWIFT
clang -Wno-deprecated-declarations -I"$WORK_ROOT/iina-bundle/include" \
  tests/libmpv_icc_macos.c "$WORK_ROOT/iina-bundle/libmpv.2.dylib" \
  -framework OpenGL -Wl,-rpath,"$WORK_ROOT/iina-bundle" \
  -o "$WORK_ROOT/icc-test"
"$WORK_ROOT/icc-test" /absolute/path/to/HDR-sample \
  "$WORK_ROOT/icc-test-results/display-p3.icc" \
  "$WORK_ROOT/icc-test-results/srgb.icc" "$WORK_ROOT/icc-test-results"
```

Set `WORK_ROOT` to an absolute build directory before running these commands.
The test saves 640×360 RGBA frames and checks pixel equality across live option
changes, including mpv 0.42 tone-mapping exposure and named/custom target gamuts.
It covers the renderer; full IINA window/display switching still needs
an app build and interactive testing.

## Performance

Current Apple Silicon AVS2 10-bit benchmark status:

- latest local comparison run shows about `1.48x` decoder speedup
- current measured average decode time improved from about `~14.2s` to about `~9.6s` in the existing validation workflow
- the reported result is from a bit-exact-validated comparison, not from a relaxed or output-changing optimization mode

## Default environment variables

Defined in `tools/common.sh`:

- `WORK_ROOT=.work`
- `ARTIFACT_ROOT=artifacts`
- `FFMPEG_VERSION=9.0.2`
- `MPV_REF=v0.42.0`
- `LIBPLACEBO_VERSION=7.387.0`
- `LICENSE_FLAVOR=gpl`
- `TARGET_ARCH=arm64`
- `FFMPEG_PREFIX=$WORK_ROOT/ffmpeg-prefix`
- `MPV_PREFIX=$WORK_ROOT/mpv-prefix`
- `LIBPLACEBO_PREFIX=$WORK_ROOT/libplacebo-prefix`
- `SOURCE_ROOT=.work/src`

Useful overrides:

- `TARGET_ARCH`
  - target architecture: `arm64` (default) or `x86_64`
- `X86_MCPU`
  - x86-64 micro-architecture target; default is `x86-64` (baseline). Set to `x86-64-v2`, `x86-64-v3`, etc. for newer instruction sets
- `LOCAL_PATCH_ROOT`
  - overrides the vendored patch root for FFmpeg, AV3A decoder SDK, davs2, and mpv patches; default is `tools/patches`
- `AV3A_GIT_URL` / `AV3A_GIT_REF`
  - git source for AV3A; defaults to `https://github.com/nilaoda/Sourcecodeforplayer`
  - default ref: `e7d244d29454eb04c968cd98a30587303a9c15f8`
- `DAVS2_EXTRA_CFLAGS`
  - appends extra `davs2-10bit` compiler flags; on `arm64`, the default is tuned to remain friendly to Apple Silicon vectorization and the vendored NEON patch stack
- `DAVS2_EXTRA_LDFLAGS`
  - appends extra `davs2-10bit` linker flags
- `MPV_EXTRA_MESON_FLAGS`
  - appends extra Meson flags for mpv

## Artifacts

By default, artifacts are written to `artifacts`

Common outputs include:

- `ffmpeg-cli-bundle-macos-{arch}-gpl-ffmpeg-9.0.2.zip`
  - CLI test bundle for direct AVS+ / AVS2 decoder and filter validation
  - `{arch}` is `arm64` or `x86_64` depending on the build target
- `iina-mpv-bundle-macos-{arch}-gpl-ffmpeg-9.0.2-mpv-v0.42.0.zip`
  - dylib bundle for IINA / `deps/lib`
- `ffmpeg-cli-bundle-manifest.txt`
  - dependency report for the CLI bundle
- `iina-bundle-manifest.txt`
  - dependency report for the IINA dylib bundle

## GitHub Actions

A single workflow (`build-macos-media-stack.yml`) builds **both arm64 and x86_64** in parallel via matrix strategy. Both architectures use `macos-15` arm64 runners; x86_64 cross-compiles via Rosetta with Homebrew in `/usr/local`. The release job also uses `macos-15`. A failure in one architecture does not cancel the other build.

The Intel Homebrew and `homebrew-core` repositories are pinned to their 2026-08-31 snapshots, before Homebrew stopped producing Intel/Sonoma bottles. The workflow bootstraps these Git repositories directly because the current Homebrew installer rejects Intel installations. Automatic updates and API formula downloads are disabled for the Intel job so dependency installation continues to use the pinned bottle metadata. The pinned Homebrew can use the older Sonoma bottles on macOS 15. To refresh Intel dependencies, review both `X86_HOMEBREW_*_REF` values together and verify that the required Sonoma bottles remain available.

The pinned Intel snapshot has no Sonoma bottles for `expat`, `openssl@3`, or `mujs`. The workflow explicitly installs these three formulae with `--build-from-source` before installing the remaining dependencies from bottles; Homebrew otherwise rejects these source builds on a Tier 3 configuration. Before installation, the workflow removes only the full upstream `make test` invocation from the pinned OpenSSL formula, saving about 16 minutes in the observed Rosetta build. The edit requires an exact single match and fails if the formula changes. OpenSSL compilation and installation, along with the media-stack smoke tests, still run.

The AV3A source repository is private. Before running the workflow, configure the `AV3A_SOURCE_TOKEN` Actions secret on this repository with a token that can read `nilaoda/Sourcecodeforplayer` (for a fine-grained PAT, grant that repository **Contents: read**). The workflow checks for this secret before installing dependencies, uses it for a separate pinned source checkout with credential persistence disabled, and passes the local checkout to the build through `AV3A_GIT_URL`. Local builds can continue to use their existing Git authentication or set `AV3A_GIT_URL` to a local Git repository containing the pinned ref.

Inputs:

- `publish_release`
  - whether to publish a GitHub Release
- `release_tag`
  - optional custom release tag

The workflow structure:

1. **build** job (matrix): each architecture builds independently and uploads artifacts
2. **release** job: collects both arch artifacts and publishes them to a single GitHub Release

Both arch bundles (iina-mpv-bundle + ffmpeg-cli-bundle) end up in the same release, so downstream consumers like `iina-avs` can pull them by tag.

## Current status

- both Apple Silicon (arm64) and Intel (x86-64) FFmpeg / `libmpv` / IINA dependency builds are supported
- on arm64, `davs2-10bit` builds successfully with the vendored AArch64 NEON optimization stack enabled by default
- on x86-64, `davs2-10bit` builds with SSE128 10-bit acceleration and AVX2 IDCT/IDWT and motion-compensation interpolation; the x86 assembly/intrinsic code path was previously blocked by a forced `asm="no"` flag in the upstream configure, which is now fixed via the 0011 patch
- the current Apple Silicon `davs2-10bit` patch stack has been validated against bit-exact decode checks while significantly improving AVS2 10-bit decode throughput in local benchmark runs
- the AVS+ patch stack preserves reliable progressive / interlaced scan tagging for downstream tools
- AVS2 sequence-display color metadata is now propagated through `davs2-10bit` and FFmpeg, so basic tags such as range, BT.2020 matrix / primaries, and HLG transfer characteristics are visible to downstream players and tools
