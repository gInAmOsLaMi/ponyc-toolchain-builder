# ponyc-toolchain-builder — PRO (accelerated)

An accelerated, colourised build script for three side-by-side `ponyc` compiler
toolchains (ASan, TSan, release + LTO) plus the self-hosted tools. It builds the
same output as `build-ponyc-suite.sh`, but uses Ninja, ccache, lld, selective
target building, incremental build directories, and bounded log polling to cut
wall-clock time — especially on re-runs.

- **Script:** [`build-ponyc-suite-pro.sh`](build-ponyc-suite-pro.sh)
- **Original script:** [`build-ponyc-suite.sh`](build-ponyc-suite.sh)
- **Colour-only variant:** [`build-ponyc-suite-color.sh`](build-ponyc-suite-color.sh)

## What's New & Upstream Alignment

Updated following code review from the `ponylang` maintainers and upstream `ponyc` issues ([`ponyc#7127`]([https://github.com](https://github.com/ponylang/ponyc/issues/7127)) and [`ponyc#7128`]([https://github.com](https://github.com/ponylang/ponyc/issues/7128))):

- **ASIO-Safe Sanitizer Defaults:** `systematic_testing`, `runtimestats`, and `runtimestats_messages` are now **opt-in** (`ENABLE_EXTRA_INSTRUMENTATION=1` or `[y/N]` in Custom Selection). Enabling `systematic_testing` disables the Pony runtime's ASIO thread (breaking sockets, timers, signals, and `stdin`), so `ponyc-asan` and `ponyc-tsan` now default to pure sanitizers, UBSan, coverage, and reach instrumentation to keep networked applications working out of the box.
- **Explicit `ponyc-compiler` Install Target ([`ponyc#6749`]([https://github.com](https://github.com/ponylang/ponyc/pull/6749))):** Added `ponyc-compiler` to `INSTALL_REQUIRED_TARGETS` and `CORE_TARGETS` so selective `--target` builds stay aligned with upstream `CMakeLists.txt` install rules.
- **True Incremental Rebuilds:** Removed the `Unix Makefiles` build-directory wipe workaround when instrumentation flags change—CMake tracks per-target compile flags automatically and recompiles only affected objects.

## Features

### Speed

| Optimisation | What it does | Fallback |
| :--- | :--- | :--- |
| **Ninja** | Uses the Ninja generator for ponyc builds when `ninja` is installed. | Unix Makefiles |
| **Install-only targets** | Builds only `ponyc`, `ponylink`, `ponyc-compiler`, `libponyrt_bc`, `crt_objects`, and the six self-hosted tools, skipping unit-test and benchmark executables that also live under `ALL`. | Full `ALL` build when `RUN_TESTS=1` or `BUILD_ONLY_INSTALL=0` |
| **ccache** | Uses ccache as the CMake compiler launcher for ponyc; injects ccache masquerade compilers into a fresh vendored-LLVM configure. | Disabled when ccache is absent or `USE_CCACHE=0` |
| **lld** | Links ponyc with `-fuse-ld=lld` on Linux/clang toolchains. | System linker |
| **Incremental build dirs** | `build_release_asan`, `build_release_tsan`, and the conventional release dir are kept between runs instead of being deleted every time; CMake automatically tracks per-target compile-flag changes across both Ninja and Unix Makefiles. | Set `CLEAN_BUILD=1` to wipe them |
| **Release dir reuse** | Reuses the conventional `build/build_<preset>` release build if it holds a release configuration. If it still holds a sanitizer configuration, a separate `build/build_<preset>_release` dir is used instead of mixing object files. | — |
| **Bounded log polling** | Each progress update reads only the tail of the build log (256 KiB) instead of rescanning the whole file every half second. | — |
| **Early exit** | If every toolchain is deselected, exits before building LLVM. | — |

> The first cold vendored-LLVM build still dominates the total time. The savings
> above apply to the three ponyc toolchains and are largest on re-runs.

### User interface

- Rainbow rules, coloured banner, and a **Build Acceleration** summary
  (generator, ccache, linker, target mode, rebuild mode, jobs).
- Per-stage colours, gradient progress bars (`█`/`░`), spinner, elapsed time,
  and **ETA**.
- Green `✔` completion, yellow `[ SKIPPED ]`, magenta `[ WARNING ]`,
  red `✖ FAILED`.
- Styled interactive selection for toolchains and instrumentation (with opt-in prompts for ASIO-disabling flags).
- **Stage timings** and total time in the completion summary.
- Failure handling prints only the last `LOG_TAIL_LINES` lines (default 200),
  highlights error lines, and **keeps the full log** under `build/logs/`.
- Colours disable automatically when output is piped, `NO_COLOR` is set, or
  `TERM=dumb`; `FORCE_COLOR=1` overrides this.
## Included toolchains & binaries

| Command | Sanitizer & instrumentation flags | Primary use case |
| :--- | :--- | :--- |
| **`ponyc-asan`** | `address_sanitizer`, `pool_memalign`, `undefined_behavior_sanitizer`, `coverage`, `reach_instrument` (`LTO=OFF`) | Memory corruption, leaks, UB (keeps ASIO/networking active) |
| **`ponyc-tsan`** | `thread_sanitizer`, `undefined_behavior_sanitizer`, `coverage`, `reach_instrument` (`LTO=OFF`) | Data races and synchronisation issues (keeps ASIO/networking active) |
| **`ponyc`** | Clean release preset (`PONY_USE_LTO=ON`, no sanitizers) | Production/release builds with LTO |
| **`pony-lsp` / `pony-lint` / `pony-doc`** | Self-hosted tools built with `PONY_THIN_LTO=1` | Language server, linter, docs generator |

> **Opt-in runtime/deterministic flags:** `systematic_testing`, `runtimestats`, and `runtimestats_messages` are **disabled by default** because `systematic_testing` turns off the Pony runtime's ASIO thread (breaking sockets, timers, signals, and `stdin`). Enable them on demand with `ENABLE_EXTRA_INSTRUMENTATION=1` or in the interactive **Custom Selection** menu.

The install rules also install `pony-dep`, `pony-agent-server`, and
`pony-mutate` into the versioned install tree; those are not linked into
`BIN_DIR`.

> **Install prerequisite:** ponyc's CMake install rules install `ponylink`,
> `ponyc-compiler`, and all six self-hosted tool binaries unconditionally. A
> `ponyc`-only build cannot be installed, so every toolchain build includes
> that install set.

## Usage

1. Clone the official `ponyc` repository with submodules (or add them to an
   existing clone):

   ```bash
   git clone --recurse-submodules https://github.com/ponylang/ponyc.git
   cd ponyc

   # existing clone only:
   git submodule update --init --recursive
   ```

2. Copy the PRO script into the root of the `ponyc` checkout and run it:

   ```bash
   cp /path/to/ponyc-toolchain-builder/build-ponyc-suite-pro.sh .
   chmod +x build-ponyc-suite-pro.sh
   ./build-ponyc-suite-pro.sh
   ```

   > Do not run two builder scripts at the same time against one checkout. They
   > share `build/libs` and the CMake output directories.

### Interactive selection

When run from a terminal:

- **Full Suite** — ASan + TSan + release with default sanitizer and coverage
  instrumentation (ASIO-safe).
- **Custom Selection** — choose which toolchains to build, toggle default
  instrumentation options (`undefined_behavior_sanitizer`, `coverage`,
  `reach_instrument`), and optionally opt into `systematic_testing`,
  `runtimestats`, and `runtimestats_messages`.

The self-hosted tools are always built; they are not selectable.

## Configuration

All variables are optional and can be set before the command.

### General

| Variable | Default | Description |
| :--- | :--- | :--- |
| `INTERACTIVE` | `1` | `0` skips the menu and builds the full suite unattended (also auto-detected for non-TTY/CI). |
| `ENABLE_EXTRA_INSTRUMENTATION` | `0` | `1` opts into `systematic_testing`, `runtimestats`, and `runtimestats_messages` on sanitizer builds (disables the ASIO thread). |
| `PREFIX_BASE` | `/opt` | Base directory for `ponyc`, `ponyc-asan`, and `ponyc-tsan`. |
| `BIN_DIR` | `/usr/local/bin` | Symlink directory (`ponyc`, `ponyc-asan`, `ponyc-tsan`, `pony-lsp`, `pony-lint`, `pony-doc`). Set to `""` to skip. |
| `BUILD_TYPE` | `release` | Base CMake preset (`release` or `debug`). |
| `INSTALL_DEPS` | `1` | `0` skips dependency checks and package installation. |
| `RUN_TESTS` | `0` | `1` runs `ctest -L ci-core` after each toolchain. Forces a full `ALL` build so test binaries exist. |
| `JOBS` | auto | Parallel build jobs (`nproc` on Linux, `sysctl -n hw.ncpu` on BSD/macOS). |
| `NO_COLOR` | unset | Disables colour/ANSI output when set. |
| `FORCE_COLOR` | unset | `1` forces colour even when stdout is not a TTY. |

### PRO / acceleration knobs

| Variable | Default | Description |
| :--- | :--- | :--- |
| `USE_NINJA` | `auto` | `0` disables Ninja; any other value uses it when installed. |
| `USE_CCACHE` | `auto` | `0` disables ccache; any other value uses it when installed. |
| `USE_LLD` | `auto` | `0` disables lld; used on Linux/clang when `ld.lld` is available. |
| `BUILD_ONLY_INSTALL` | `auto` | `auto` skips test/benchmark targets unless `RUN_TESTS=1`. `0` builds the full `ALL` target. `1` forces install-only (but `RUN_TESTS=1` still forces `ALL`). |
| `CLEAN_BUILD` | `0` | `1` wipes each toolchain build dir before configuring. |
| `KEEP_LOGS` | `0` | `1` keeps successful stage logs under `BUILD_LOG_DIR`. |
| `LOG_TAIL_LINES` | `200` | Number of failure-log lines to print (`0` prints the whole log). |
| `BUILD_LOG_DIR` | `build/logs` | Per-stage log directory. |

### Examples

```bash
# Unattended full suite with defaults (ASIO/networking active)
INTERACTIVE=0 ./build-ponyc-suite-pro.sh

# Include opt-in systematic_testing and runtimestats in sanitizer builds
ENABLE_EXTRA_INSTRUMENTATION=1 ./build-ponyc-suite-pro.sh

# User-local install, no sudo
PREFIX_BASE="\(HOME/.local/opt" BIN_DIR="\)HOME/.local/bin" ./build-ponyc-suite-pro.sh

# Maximum compatibility: Make + system linker, no ccache
USE_NINJA=0 USE_CCACHE=0 USE_LLD=0 ./build-ponyc-suite-pro.sh

# Force a clean rebuild of every toolchain
CLEAN_BUILD=1 ./build-ponyc-suite-pro.sh

# Full ALL build (test binaries included) and run ci-core
RUN_TESTS=1 ./build-ponyc-suite-pro.sh

# Keep successful logs for inspection
KEEP_LOGS=1 ./build-ponyc-suite-pro.sh
```

## Build directory layout

| Path | Contents |
| :--- | :--- |
| `build/build_<preset>_asan` | ASan toolchain build tree (incremental) |
| `build/build_<preset>_tsan` | TSan toolchain build tree (incremental) |
| `build/build_<preset>` | Release build tree; reused by the colour/standard scripts when it holds a release configuration |
| `build/build_<preset>_release` | Fallback release tree when the conventional dir holds a sanitizer configuration |
| `build/<config>-<uses>` | CMake output directory (`ponyc`, `ponylink`, `ponyc-compiler`, tools) |
| `build/libs` | Vendored LLVM + support libraries (shared across all toolchains) |
| `build/logs` | Per-stage logs (failed stage logs kept automatically; all kept when `KEEP_LOGS=1`) |

Existing build directories keep the generator they were configured with, so
object files remain reusable. Use `CLEAN_BUILD=1` to switch generators or force
a full rebuild.

## Troubleshooting

| Symptom | Action |
| :--- | :--- |
| `file INSTALL cannot find .../ponylink` or `.../ponyc-compiler` | You are using an old script that built only `--target ponyc`. The PRO script always builds the full install set (`ponyc`, `ponylink`, `ponyc-compiler`, and tools); rerun it. |
| Sockets, timers, signals, or `stdin` fail under `ponyc-asan` / `ponyc-tsan` | Ensure `systematic_testing` is not enabled—it turns off the Pony runtime's ASIO thread. Rebuild with the defaults (`ENABLE_EXTRA_INSTRUMENTATION=0`). |
| LLVM rebuild starts again | `build/libs/lib/cmake/llvm/LLVMConfig.cmake` was missing, so the incomplete cache was removed. Let the libs build finish once. |
| Ninja not used | Install `ninja` (`ninja-build` on Debian/Fedora, `ninja` on Arch/Alpine, `brew install ninja` on macOS) or check `USE_NINJA`. |
| ccache not used | Install `ccache`; on Debian the masquerade wrappers live under `/usr/lib/ccache`. |
| Build failed | The last 200 log lines are printed and the full log path is shown; logs stay under `build/logs/`. Raise `LOG_TAIL_LINES` if needed. |
| Need to change instrumentation | Rerun the script with your updated `ENABLE_EXTRA_INSTRUMENTATION` or Custom Selection choices; CMake tracks per-target compile-flag changes automatically across both Ninja and Unix Makefiles without wiping the build directory. |

## Requirements

- CMake 3.25+, a C/C++ toolchain (Clang preferred), Python 3, and the OpenSSL
  and zlib development headers.
- Git submodules (`lib/llvm/src`) for a source checkout.
- Optional but recommended: `ninja`, `ccache`, `lld`.

## Verification

The script is syntax-checked with `bash -n` and has been exercised end-to-end
against a stubbed `cmake` for: fresh Ninja builds, Make/percent fallback,
`RUN_TESTS=1` full-`ALL` builds, failure reporting/log retention, interactive
selection (default ASIO-safe options and opt-in extra instrumentation),
no-toolchain early exit, incremental re-runs, and both release-dir reuse cases.
It has not been validated against every platform's real toolchain.

## Acknowledgments

- Built for the [Pony programming language](https://ponylang.io) and the
  official [`ponylang/ponyc`](https://github.com/ponylang/ponyc) compiler.
- Build flags and presets follow the official *Building `ponyc` from Source*
  and *Custom `ponyc` Builds* documentation.
- Thanks to the Pony developers and contributors for the CMake presets,
  `PonyUses.cmake` build infrastructure, and code review feedback.
