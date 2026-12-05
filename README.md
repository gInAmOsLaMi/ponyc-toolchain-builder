# ponyc-toolchain-builder

A cross-platform POSIX build script that compiles and installs three side-by-side `ponyc` compiler toolchains (plus self-hosted tools) from source in a single automated run, reusing the vendored LLVM build across all configurations.

## What's New & Upstream Alignment

Updated following code review from the `ponylang` maintainers and upstream `ponyc` issues ([`ponyc#7127`]([https://github.com](https://github.com/ponylang/ponyc/issues/7127)) and [`ponyc#7128`]([https://github.com](https://github.com/ponylang/ponyc/issues/7128))):

- **ASIO-Safe Sanitizer Defaults:** `systematic_testing`, `runtimestats`, and `runtimestats_messages` are now **opt-in** (`ENABLE_EXTRA_INSTRUMENTATION=1` or `[y/N]` in Custom Selection). Enabling `systematic_testing` disables the Pony runtime's ASIO thread (breaking sockets, timers, signals, and `stdin`), so `ponyc-asan` and `ponyc-tsan` now default to pure sanitizers, UBSan, coverage, and reach instrumentation so networked applications work out of the box.
- **Explicit `ponyc-compiler` Install Rules ([`ponyc#6749`]([https://github.com](https://github.com/ponylang/ponyc/pull/6749))):** Updated documentation and install-target notes to reflect `ponyc`'s unconditional installation of `ponylink`, `ponyc-compiler`, and the six self-hosted tools.

## Features

- **OS, Distro & Architecture Auto-Detection:** Automatically configures CMake presets, compilers, bitcode (`-DPONY_RUNTIME_BITCODE`), and flags for Linux, FreeBSD, OpenBSD, DragonFly BSD, and macOS.
- **Smart Dependency Verification & Auto-Install:** Checks for required CLI tools and dev headers and installs missing packages automatically via system package managers (`apt`, `dnf`, `pacman`, `apk`, `zypper`, `pkg`, `pkg_add`, `brew`).
- **Dynamic CMake Scanner & 13-Stage Progress UI:** Reads `cmake/PonyUses.cmake` at runtime, displays 13-stage progress bars (`[1/13]` to `[13/13]`), handles self-healing LLVM caches, and supports both interactive selection (full suite, or choose each toolchain and instrumentation option) and unattended CI environments (`INTERACTIVE=0`).

## Included Toolchains & Binaries

| Command | Sanitizer & Instrumentation Flags | Primary Use Case |
| :--- | :--- | :--- |
| **`ponyc-asan`** | `address_sanitizer`, `pool_memalign`, `undefined_behavior_sanitizer`, `coverage`, `reach_instrument` (`LTO=OFF`) | Detecting memory corruption, leaks, and UB (keeps ASIO/networking active) |
| **`ponyc-tsan`** | `thread_sanitizer`, `undefined_behavior_sanitizer`, `coverage`, `reach_instrument` (`LTO=OFF`) | Detecting data races and sync issues (keeps ASIO/networking active) |
| **`ponyc`** | Clean release preset (`PONY_USE_LTO=ON`, no sanitizers) | Production and release builds with LTO |
| **`pony-lsp` / `pony-lint` / `pony-doc`** | Self-hosted tools built with `PONY_THIN_LTO=1` | IDE language server, linter, and docs generator |

> **Note on `systematic_testing` & `runtimestats`:** Enabling `systematic_testing` turns off the Pony runtime's ASIO thread (which breaks sockets, timers, signals, and `stdin`). To keep networked applications working by default, `systematic_testing`, `runtimestats`, and `runtimestats_messages` are **opt-in** via `ENABLE_EXTRA_INSTRUMENTATION=1` or the interactive Custom Selection menu.

> **Note on Install Targets:** `ponyc`'s CMake install rules install `ponylink`, `ponyc-compiler`, and all six self-hosted tool binaries unconditionally, so every toolchain is built with the full `ALL` target before `cmake --install` runs — a `ponyc`-only build cannot be installed. Only `pony-lsp`, `pony-lint`, and `pony-doc` are symlinked into `BIN_DIR`; `pony-dep`, `pony-agent-server`, and `pony-mutate` remain available in the versioned install tree.

## Usage & Interactive Selection

1. **Clone the repository with submodules:**
   ```bash
   git clone --recurse-submodules https://github.com/ponylang/ponyc.git
   cd ponyc
   ```
   *(If cloned without submodules, run `git submodule update --init --recursive` inside the directory.)*

2. **Download and run the script:**
   ```bash
   curl -fsSL https://github.com/gInAmOsLaMi/ponyc-toolchain-builder/blob/6383233b6726a2b1bdddca0566c71e1aeba90cac/build-ponyc-suite.sh -o build-ponyc-suite.sh
   chmod +x build-ponyc-suite.sh
   ./build-ponyc-suite.sh
   ```
   *(Tip: Override variables like `PREFIX_BASE` or `BIN_DIR` for user-local installations without `sudo`. For an accelerated build using Ninja, ccache, and lld, see [`build-ponyc-suite-pro.sh`](build-ponyc-suite-pro.sh).)*

### Interactive Selection Options
- **Full Suite:** Builds ASan, TSan, and release toolchains with default ASIO-safe sanitizer and coverage instrumentation.
- **Custom Selection:** Allows choosing specific toolchains, toggling default instrumentation (`undefined_behavior_sanitizer`, `coverage`, `reach_instrument`), and opting into runtime/deterministic testing flags (`systematic_testing`, `runtimestats`, `runtimestats_messages`).
- *Note:* Self-hosted tools are always built automatically as required by `ponyc`'s install rules.

## Configuration, Examples & Acknowledgments

### Environment Variables
Configure the build behavior by passing variables prior to execution (e.g., `INTERACTIVE=0`, `ENABLE_EXTRA_INSTRUMENTATION=1`, `PREFIX_BASE=/opt`, `BIN_DIR=/usr/local/bin`, `BUILD_TYPE=release`, `INSTALL_DEPS=1`, `RUN_TESTS=0`, and `JOBS`).

### Quick Examples
```bash
# Unattended full-suite build (CI/Docker)
INTERACTIVE=0 ./build-ponyc-suite.sh

# Include opt-in systematic_testing and runtimestats
ENABLE_EXTRA_INSTRUMENTATION=1 ./build-ponyc-suite.sh

# User-local installation without sudo
PREFIX_BASE="\(HOME/.local/opt" BIN_DIR="\)HOME/.local/bin" ./build-ponyc-suite.sh

# Build with ctest verification and 4 parallel jobs
RUN_TESTS=1 JOBS=4 ./build-ponyc-suite.sh
```

## Acknowledgments
Built for the [Pony programming language](https://ponylang.io) and [`ponylang/ponyc`](https://github.com/ponylang/ponyc). Build flags and platform presets derive from official [Building `ponyc` from Source](https://ponylang.io) and [Custom `ponyc` Builds](https://ponylang.io) documentation. Special thanks to the Pony Developers & Contributors.
