#!/usr/bin/env bash

# Author: Albert L. Delima aka gInAmOs
# License: BSD-2-Clause
# Repository: https://github.com/gInAmOsLaMi/ponyc-toolchain-builder

# ==============================================================================
# PRO: accelerated cross-platform builder for ponyc toolchains
#       (ASan, TSan, Release+LTO) + self-hosted tools + rainbow progress UI.
#
# Supported Platforms & Architectures:
#   - Linux (x86_64, 32-bit Raspbian, 64-bit Raspbian, Asahi M1/M2+ Linux)
#   - FreeBSD, OpenBSD (doas), DragonFly BSD (gcc13)
#   - macOS (Intel & Apple Silicon)
#
# Speed knobs (all optional):
#   USE_NINJA=auto|1|0        use Ninja instead of Make when installed (default auto)
#   USE_CCACHE=auto|1|0       compile ponyc with ccache when installed (default auto)
#   USE_LLD=auto|1|0          link ponyc with lld on Linux (default auto)
#   BUILD_ONLY_INSTALL=auto   build only the binaries the install rules need,
#                             skipping unit-test/benchmark executables
#                             (auto = on, off when RUN_TESTS=1). If a future
#                             ponyc adds install artifacts, set this to 0.
#   CLEAN_BUILD=0|1           wipe each toolchain build dir first (default 0)
#   KEEP_LOGS=0|1             keep successful stage logs under build/logs
#   LOG_TAIL_LINES=200        failure-log lines to print (0 = whole log)
#   BUILD_LOG_DIR=build/logs  where per-stage logs are written
# ==============================================================================

set -euo pipefail

# ==============================================================================
# 0B. INTERRUPT HANDLING
# ==============================================================================
# Background commands started by a non-interactive shell inherit SIGINT as
# ignored, so Ctrl+C alone would leave cmake/make running. Start each build in
# its own process group (set -m) and kill that group from the trap.
BUILD_CHILD_PID=""
on_interrupt() {
    trap - INT TERM
    printf '\nInterrupted - stopping the build...\n' >&2
    if [ -n "${BUILD_CHILD_PID}" ]; then
        kill -TERM "-${BUILD_CHILD_PID}" 2>/dev/null \
            || kill -TERM "${BUILD_CHILD_PID}" 2>/dev/null || true
        sleep 0.5
        kill -KILL "-${BUILD_CHILD_PID}" 2>/dev/null || true
    fi
    exit 130
}
trap on_interrupt INT TERM

# Run clock (used by the completion summary).
TOTAL_START="${SECONDS}"
STAGE_LABELS=()
STAGE_RESULTS=()
STAGE_SECONDS=()

# ==============================================================================
# 0. COLOR & UI SETUP
# ==============================================================================
# Colors stay off when stdout is redirected/piped (CI logs, files), when
# NO_COLOR is set, or when TERM is dumb. FORCE_COLOR=1 overrides the TTY check.
COLOR_ENABLED=0
SUPPORTS_256=0
if [ "${FORCE_COLOR:-0}" = "1" ] || { [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != "dumb" ]; }; then
    COLOR_ENABLED=1
fi
if [ "${COLOR_ENABLED}" -eq 1 ] && command -v tput >/dev/null 2>&1; then
    if [ "$(tput colors 2>/dev/null || printf '0')" -ge 256 ] 2>/dev/null; then
        SUPPORTS_256=1
    fi
fi

ESC=$'\033'
C_RESET=""
C_BOLD=""
C_DIM=""
C_RED=""
C_GREEN=""
C_YELLOW=""
C_BLUE=""
C_MAGENTA=""
C_CYAN=""
C_ORANGE=""
C_PINK=""
C_PURPLE=""
C_LIME=""
C_TEAL=""
C_GRAY=""
C_LABEL=""
C_STAGE=""
C_BAR_1=""
C_BAR_2=""
C_BAR_3=""
C_BAR_4=""
C_BAR_EMPTY=""
C_CLEAR=""

if [ "${COLOR_ENABLED}" -eq 1 ]; then
    C_RESET="${ESC}[0m"
    C_BOLD="${ESC}[1m"
    C_DIM="${ESC}[2m"
    C_RED="${ESC}[1;31m"
    C_GREEN="${ESC}[1;32m"
    C_YELLOW="${ESC}[1;33m"
    C_BLUE="${ESC}[1;34m"
    C_MAGENTA="${ESC}[1;35m"
    C_CYAN="${ESC}[1;36m"

    if [ "${SUPPORTS_256}" -eq 1 ]; then
        C_ORANGE="${ESC}[38;5;208m"
        C_PINK="${ESC}[38;5;213m"
        C_PURPLE="${ESC}[38;5;141m"
        C_LIME="${ESC}[38;5;154m"
        C_TEAL="${ESC}[38;5;44m"
        C_GRAY="${ESC}[38;5;244m"
        C_LABEL="${ESC}[38;5;252m"
        C_STAGE="${ESC}[38;5;75m"
        C_BAR_1="${ESC}[38;5;213m"
        C_BAR_2="${ESC}[38;5;111m"
        C_BAR_3="${ESC}[38;5;81m"
        C_BAR_4="${ESC}[38;5;120m"
        C_BAR_EMPTY="${ESC}[38;5;240m"
    else
        C_ORANGE="${ESC}[33m"
        C_PINK="${ESC}[35m"
        C_PURPLE="${ESC}[35m"
        C_LIME="${ESC}[32m"
        C_TEAL="${ESC}[36m"
        C_GRAY="${ESC}[2m"
        C_LABEL=""
        C_STAGE="${ESC}[36m"
        C_BAR_1="${ESC}[35m"
        C_BAR_2="${ESC}[34m"
        C_BAR_3="${ESC}[36m"
        C_BAR_4="${ESC}[32m"
        C_BAR_EMPTY="${ESC}[2m"
    fi

fi

if [ -t 1 ]; then
    C_CLEAR="${ESC}[K"
fi

SPINNER=( "⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏" )

rainbow_rule() {
    local text="================================================================"
    local i
    if [ "${COLOR_ENABLED}" -eq 1 ] && [ "${SUPPORTS_256}" -eq 1 ]; then
        for ((i = 0; i < ${#text}; i++)); do
            printf '%s%s' "${ESC}[38;5;$(( 33 + (i * 5) % 190 ))m" "${text:i:1}"
        done
        printf '%s\n' "${C_RESET}"
    else
        printf '%s%s%s\n' "${C_PURPLE}" "${text}" "${C_RESET}"
    fi
}

print_banner() {
    printf '\n'
    rainbow_rule
    printf '  %s%s%s\n' "${C_BOLD}${C_PINK}" "PONYC TOOLCHAIN BUILDER · PRO" "${C_RESET}"
    printf '  %s%s%s\n' "${C_GRAY}" "ASan  ·  TSan  ·  Release  ·  self-hosted tools" "${C_RESET}"
    rainbow_rule
    printf '\n'
}

print_section() {
    printf '\n %s▸ %s%s\n' "${C_PINK}${C_BOLD}" "$1" "${C_RESET}"
    printf ' %s\n' "${C_DIM}────────────────────────────────────────────────────────────${C_RESET}"
}

ui_label() {
    printf '%s%-38s%s' "${C_LABEL}${C_BOLD}" "$1" "${C_RESET}"
}

ui_found() {
    printf '%s[ FOUND ]%s' "${C_GREEN}${C_BOLD}" "${C_RESET}"
}

ui_skipped() {
    printf '%s[ SKIPPED ]%s' "${C_YELLOW}${C_BOLD}" "${C_RESET}"
}

ui_failed() {
    printf '%s[ FAILED ]%s' "${C_RED}${C_BOLD}" "${C_RESET}"
}

ui_warning() {
    printf '%s[ WARNING ]%s' "${C_MAGENTA}${C_BOLD}" "${C_RESET}"
}

ui_missing() {
    printf '%s[ MISSING ]%s' "${C_MAGENTA}${C_BOLD}" "${C_RESET}"
}

ui_arrow() {
    printf '%s➜%s' "${C_CYAN}" "${C_RESET}"
}

ui_stage_label() {
    local label="$1"
    local tag rest tag_len rest_width n
    local colors=( "${C_CYAN}" "${C_BLUE}" "${C_PURPLE}" "${C_MAGENTA}" "${C_PINK}" "${C_TEAL}" )

    if [[ "${label}" =~ ^(\[[0-9]+/[0-9]+\])(.*)$ ]]; then
        tag="${BASH_REMATCH[1]}"
        rest="${BASH_REMATCH[2]}"
        tag_len=${#tag}
        rest_width=$(( 38 - tag_len ))
        n="${tag#\[}"
        n="${n%%/*}"
        printf '%s%s%s' "${colors[$(( (n - 1) % 6 ))]}" "${C_BOLD}" "${tag}"
        printf '%s%-*s%s' "${C_LABEL}" "${rest_width}" "${rest}" "${C_RESET}"
    else
        printf '%s%-38s%s' "${C_LABEL}${C_BOLD}" "${label}" "${C_RESET}"
    fi
}

draw_bar() {
    local pct="$1"
    local filled=$(( pct / 5 ))
    local empty=$(( 20 - filled ))
    local i out=""
    local palette=( "${C_BAR_1}" "${C_BAR_2}" "${C_BAR_3}" "${C_BAR_4}" )

    if [ "${COLOR_ENABLED}" -eq 1 ]; then
        for ((i = 0; i < filled; i++)); do
            out+="${palette[$(( i * 4 / 20 ))]}█"
        done
        out+="${C_BAR_EMPTY}"
        for ((i = 0; i < empty; i++)); do
            out+="░"
        done
        out+="${C_RESET}"
    else
        for ((i = 0; i < filled; i++)); do out+="#"; done
        for ((i = 0; i < empty; i++)); do out+="-"; done
    fi
    printf '%s' "${out}"
}

pct_color() {
    if [ "$1" -lt 34 ]; then
        printf '%s' "${C_ORANGE}"
    elif [ "$1" -lt 67 ]; then
        printf '%s' "${C_YELLOW}"
    elif [ "$1" -lt 100 ]; then
        printf '%s' "${C_LIME}"
    else
        printf '%s' "${C_GREEN}"
    fi
}

format_elapsed() {
    local s="$1"
    if [ "${s}" -ge 60 ]; then
        printf '%dm%02ds' "$(( s / 60 ))" "$(( s % 60 ))"
    else
        printf '%ds' "${s}"
    fi
}

draw_progress() {
    local label="$1"
    local pct="$2"
    local elapsed="$3"
    local spin="$4"
    local eta="${5:-}"
    printf '\r%s%s %s %s%3d%%%s %s%s%s %s%s%s' \
        "${C_CLEAR}" \
        "$(ui_stage_label "${label}")" \
        "$(draw_bar "${pct}")" \
        "$(pct_color "${pct}")" "${pct}" "${C_RESET}" \
        "${C_DIM}" "${spin}" "${C_RESET}" \
        "${C_DIM}" "${elapsed}" "${C_RESET}"
    if [ -n "${eta}" ]; then
        printf ' %s%s%s' "${C_DIM}" "${eta}" "${C_RESET}"
    fi
}

print_completed() {
    local label="$1"
    local note="${2:-done}"
    printf '\r%s%s %s %s✔ %s%s\n' \
        "${C_CLEAR}" \
        "$(ui_stage_label "${label}")" \
        "$(draw_bar 100)" \
        "${C_GREEN}${C_BOLD}" "${note}" "${C_RESET}"
}

print_skipped() {
    local label="$1"
    local reason="$2"
    record_stage "${label}" "SKIPPED" "0s"
    printf '%s %s %s\n' "$(ui_stage_label "${label}")" "$(ui_skipped)" "${reason}"
}

print_footer() {
    local total
    total="$(format_elapsed $(( SECONDS - TOTAL_START )))"
    printf '\n'
    rainbow_rule
    printf '  %s✔ BUILD RUN COMPLETE%s   %s(total %s)%s\n' \
        "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_DIM}" "${total}" "${C_RESET}"

    if [ "${#STAGE_LABELS[@]}" -gt 0 ]; then
        printf '\n  %sStage timings%s\n' "${C_PINK}${C_BOLD}" "${C_RESET}"
        local i status_color
        for ((i = 0; i < ${#STAGE_LABELS[@]}; i++)); do
            case "${STAGE_RESULTS[$i]}" in
                OK) status_color="${C_GREEN}" ;;
                cached) status_color="${C_TEAL}" ;;
                SKIPPED) status_color="${C_YELLOW}" ;;
                *) status_color="${C_GRAY}" ;;
            esac
            printf '    %s%-38s%s %s%6s%s  %s%s%s\n' \
                "${C_GRAY}" "${STAGE_LABELS[$i]}" "${C_RESET}" \
                "${C_DIM}" "${STAGE_SECONDS[$i]}" "${C_RESET}" \
                "${status_color}" "${STAGE_RESULTS[$i]}" "${C_RESET}"
        done
    fi

    printf '\n'
    if [ "${SUPPORTS_SANITIZERS}" -eq 1 ] && [ "${BUILD_ASAN}" -eq 1 ]; then
        printf '  %s•%s %-12s %s%s/ponyc-asan/bin/ponyc%s  %s(ASan + UBSan + instrumentation)%s\n' \
            "${C_CYAN}" "${C_RESET}" "ponyc-asan" "${C_GRAY}" "${PREFIX_BASE}" "${C_RESET}" \
            "${C_DIM}" "${C_RESET}"
    fi
    if [ "${SUPPORTS_SANITIZERS}" -eq 1 ] && [ "${BUILD_TSAN}" -eq 1 ]; then
        printf '  %s•%s %-12s %s%s/ponyc-tsan/bin/ponyc%s  %s(TSan + UBSan + instrumentation)%s\n' \
            "${C_CYAN}" "${C_RESET}" "ponyc-tsan" "${C_GRAY}" "${PREFIX_BASE}" "${C_RESET}" \
            "${C_DIM}" "${C_RESET}"
    fi
    if [ "${BUILD_RELEASE}" -eq 1 ]; then
        printf '  %s•%s %-12s %s%s/ponyc/bin/ponyc%s     %s(release + LTO)%s\n' \
            "${C_CYAN}" "${C_RESET}" "ponyc" "${C_GRAY}" "${PREFIX_BASE}" "${C_RESET}" \
            "${C_DIM}" "${C_RESET}"
        printf '  %s•%s %-12s %s%s/ponyc/bin/%s%s\n' \
            "${C_CYAN}" "${C_RESET}" "tools" "${C_GRAY}" "${PREFIX_BASE}" "pony-lsp, pony-lint, pony-doc, pony-dep, pony-agent-server, pony-mutate" "${C_RESET}"
    fi
    if [ -n "${BIN_DIR}" ]; then
        printf '  %s↳ symlinks in %s%s\n' "${C_GRAY}" "${BIN_DIR}" "${C_RESET}"
    fi
    if [ "${KEEP_LOGS}" = "1" ]; then
        printf '  %s↳ logs in %s%s\n' "${C_GRAY}" "${BUILD_LOG_DIR}" "${C_RESET}"
    fi
    rainbow_rule
    printf '\n'
}

# ==============================================================================
# 1. REPOSITORY VALIDATION
# ==============================================================================
if [ ! -f "CMakeLists.txt" ] || [ ! -f "cmake/PonyUses.cmake" ]; then
    printf '%sError:%s Run this script from the root of the ponyc repository.\n' \
        "${C_RED}${C_BOLD}" "${C_RESET}" >&2
    exit 1
fi

print_banner

# ==============================================================================
# 2. OS, DISTRO & ARCHITECTURE DETECTION
# ==============================================================================
ui_label "Checking OS & Architecture"
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
DISTRO_DISPLAY="${OS_NAME} (${ARCH_NAME})"
DISTRO_ID=""
SUPPORTS_SANITIZERS=1
USE_GCC_TOOLCHAIN=0
PRESET_PREFIX=""
FORCE_LTO_OFF=0
LIBS_CMAKE_ARGS=()
CONFIG_CMAKE_ARGS=()

case "${OS_NAME}" in
    Linux)
        DEFAULT_JOBS="$(nproc)"
        ASAN_BUILD_ENV="detect_leaks=0"
        if [ -f /etc/os-release ]; then
            # shellcheck disable=SC1091
            . /etc/os-release
            DISTRO_ID="${ID:-}"
            DISTRO_DISPLAY="${PRETTY_NAME:-Linux} (${ARCH_NAME})"
        fi

        case "${ARCH_NAME}" in
            armv7l|armv6l)
                DISTRO_DISPLAY="${DISTRO_DISPLAY} [32-bit ARM / GCC]"
                USE_GCC_TOOLCHAIN=1
                FORCE_LTO_OFF=1
                LIBS_CMAKE_ARGS+=("-DCMAKE_C_COMPILER=gcc" "-DCMAKE_CXX_COMPILER=g++")
                CONFIG_CMAKE_ARGS+=(
                    "-DCMAKE_C_COMPILER=gcc"
                    "-DCMAKE_CXX_COMPILER=g++"
                    "-DCMAKE_C_FLAGS=-march=native -mtune=native"
                    "-DCMAKE_CXX_FLAGS=-march=native -mtune=native"
                )
                ;;
            aarch64|arm64)
                if grep -qiE 'apple|asahi' /proc/device-tree/compatible /sys/devices/virtual/dmi/id/sys_vendor 2>/dev/null || [ "${DISTRO_ID}" = "fedora-asahi-remix" ]; then
                    DISTRO_DISPLAY="${DISTRO_DISPLAY} [Asahi ARMv8]"
                    PRESET_PREFIX="armv8-"
                elif [ -f /etc/rpi-issue ] || [ "${DISTRO_ID}" = "raspbian" ] || grep -qi 'raspberry pi' /proc/device-tree/model 2>/dev/null; then
                    DISTRO_DISPLAY="${DISTRO_DISPLAY} [64-bit Raspbian ARMv8-A]"
                    PRESET_PREFIX="armv8-a-"
                    LIBS_CMAKE_ARGS+=("-DPONY_PIC_FLAG=-fPIC")
                    CONFIG_CMAKE_ARGS+=("-DPONY_PIC_FLAG=-fPIC")
                fi
                ;;
        esac
        ;;
    FreeBSD)
        DEFAULT_JOBS="$(sysctl -n hw.ncpu)"
        ASAN_BUILD_ENV="detect_leaks=0:detect_container_overflow=0"
        DISTRO_DISPLAY="FreeBSD $(uname -r) (${ARCH_NAME})"
        ;;
    OpenBSD)
        DEFAULT_JOBS="$(sysctl -n hw.ncpu)"
        ASAN_BUILD_ENV=""
        SUPPORTS_SANITIZERS=0
        DISTRO_DISPLAY="OpenBSD $(uname -r) (${ARCH_NAME})"
        ;;
    DragonFly)
        DEFAULT_JOBS="$(sysctl -n hw.ncpu)"
        ASAN_BUILD_ENV=""
        SUPPORTS_SANITIZERS=0
        USE_GCC_TOOLCHAIN=1
        FORCE_LTO_OFF=1
        DISTRO_DISPLAY="DragonFly BSD $(uname -r) (${ARCH_NAME})"
        LIBS_CMAKE_ARGS+=("-DCMAKE_C_COMPILER=/usr/local/bin/gcc13" "-DCMAKE_CXX_COMPILER=/usr/local/bin/g++13")
        CONFIG_CMAKE_ARGS+=("-DCMAKE_C_COMPILER=/usr/local/bin/gcc13" "-DCMAKE_CXX_COMPILER=/usr/local/bin/g++13")
        ;;
    Darwin)
        DEFAULT_JOBS="$(sysctl -n hw.ncpu)"
        ASAN_BUILD_ENV="detect_leaks=0:detect_container_overflow=0"
        DISTRO_DISPLAY="macOS $(sw_vers -productVersion 2>/dev/null || uname -r) (${ARCH_NAME})"
        ;;
    *)
        printf ' %s %sUnsupported operating system: %s%s\n' \
            "$(ui_failed)" "${C_RED}" "${OS_NAME}" "${C_RESET}" >&2
        exit 1
        ;;
esac

printf ' %s %s %s\n' "$(ui_found)" "$(ui_arrow)" "${DISTRO_DISPLAY}"

PREFIX_BASE="${PREFIX_BASE:-/opt}"
BIN_DIR="${BIN_DIR:-/usr/local/bin}"
BUILD_TYPE="${BUILD_TYPE:-release}"
INSTALL_DEPS="${INSTALL_DEPS:-1}"
RUN_TESTS="${RUN_TESTS:-0}"
JOBS="${JOBS:-${DEFAULT_JOBS}}"
USE_NINJA="${USE_NINJA:-auto}"
USE_CCACHE="${USE_CCACHE:-auto}"
USE_LLD="${USE_LLD:-auto}"
BUILD_ONLY_INSTALL="${BUILD_ONLY_INSTALL:-auto}"
CLEAN_BUILD="${CLEAN_BUILD:-0}"
KEEP_LOGS="${KEEP_LOGS:-0}"
LOG_TAIL_LINES="${LOG_TAIL_LINES:-200}"
BUILD_LOG_DIR="${BUILD_LOG_DIR:-build/logs}"

ACTIVE_PRESET="${PRESET_PREFIX}${BUILD_TYPE}"

case "${LOG_TAIL_LINES}" in
    ''|*[!0-9]*) LOG_TAIL_LINES=200 ;;
esac
case "${CLEAN_BUILD}" in
    0|1) ;;
    *) CLEAN_BUILD=0 ;;
esac
case "${KEEP_LOGS}" in
    0|1) ;;
    *) KEEP_LOGS=0 ;;
esac

# ==============================================================================
# 3. PRIVILEGE ESCALATION (SUDO / DOAS KEEP-ALIVE)
# ==============================================================================
SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    if [ "${OS_NAME}" = "OpenBSD" ] && command -v doas >/dev/null 2>&1; then
        SUDO="doas"
        ${SUDO} true
    else
        SUDO="sudo"
        ${SUDO} -v
        while true; do ${SUDO} -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &
    fi
fi

# ==============================================================================
# 4. PROGRESS RUNNER (Ninja/Make aware, ETA, bounded log reads, persistent logs)
# ==============================================================================
slugify() {
    printf '%s' "$1" \
        | sed -e 's/\[//g' -e 's/\]//g' \
        | sed -e 's/[^A-Za-z0-9._-]/_/g' -e 's/__*/_/g' \
        | sed -e 's/^_//' -e 's/_$//'
}

record_stage() {
    STAGE_LABELS+=("$1")
    STAGE_RESULTS+=("$2")
    STAGE_SECONDS+=("$3")
}

# Read only the tail of the (potentially huge) build log and derive a percent
# from either Make's "[ 42%]" or Ninja's "[42/123]" progress markers.
poll_progress() {
    local file="$1"
    local chunk last n d
    chunk="$(tail -c 262144 "${file}" 2>/dev/null || true)"
    last="$(printf '%s\n' "${chunk}" | tr '\r' '\n' \
        | grep -oE '\[ *[0-9]+%\]|\[[0-9]+/[0-9]+\]' | tail -n 1 || true)"

    case "${last}" in
        *%*)
            printf '%s' "$(printf '%s' "${last}" | tr -dc '0-9')"
            ;;
        \[*/*\])
            n="${last#\[}"
            n="${n%%/*}"
            d="${last##*/}"
            d="${d%\]}"
            case "${n}${d}" in
                ''|*[!0-9]*) return 0 ;;
            esac
            if [ "${d}" -gt 0 ]; then
                printf '%s' "$(( n * 100 / d ))"
            fi
            ;;
    esac
}

highlight_log() {
    local line
    while IFS= read -r line; do
        case "${line}" in
            *[Ee]rror*|*FAILED*|*failed*|*[Ff]atal*)
                printf '  %s%s%s\n' "${C_RED}" "${line}" "${C_RESET}" >&2
                ;;
            *)
                printf '  %s\n' "${line}" >&2
                ;;
        esac
    done
}

run_with_progress() {
    local label="$1"
    shift
    local install_label=""
    if [ "${1:-}" = "--install-label" ]; then
        install_label="$2"
        shift 2
    fi

    mkdir -p "${BUILD_LOG_DIR}"
    local log_file
    log_file="${BUILD_LOG_DIR}/$(slugify "${label}").log"
    : > "${log_file}"

    local start_time="${SECONDS}"
    local pct=0
    local install_started=0
    local spin_idx=0
    local spin_count=${#SPINNER[@]}

    draw_progress "${label}" 0 "0s" "${SPINNER[0]}" ""

    set +e
    set -m
    "$@" >"${log_file}" 2>&1 &
    local cmd_pid=$!
    BUILD_CHILD_PID="${cmd_pid}"
    set +m

    while kill -0 "${cmd_pid}" 2>/dev/null; do
        local latest
        latest="$(poll_progress "${log_file}")"
        if [ -n "${latest}" ] && [ "${latest}" -le 100 ]; then
            pct="${latest}"
        fi

        local elapsed
        elapsed="$(format_elapsed $(( SECONDS - start_time )))"

        if [ -n "${install_label}" ] && [ "${pct}" -eq 100 ]; then
            local inst_count
            inst_count="$(tail -c 1048576 "${log_file}" 2>/dev/null | grep -c '^-- Installing:' || true)"
            if [ "${inst_count}" -gt 0 ]; then
                if [ "${install_started}" -eq 0 ]; then
                    print_completed "${label}" "built"
                    record_stage "${label}" "OK" "${elapsed}"
                    install_started=1
                fi
                local inst_pct=$(( inst_count * 100 / 260 ))
                [ "${inst_pct}" -gt 99 ] && inst_pct=99
                draw_progress "${install_label}" "${inst_pct}" "${elapsed}" "${SPINNER[${spin_idx}]}" ""
                spin_idx=$(( (spin_idx + 1) % spin_count ))
                sleep 0.5
                continue
            fi
        fi

        local eta=""
        if [ "${pct}" -ge 5 ] && [ "${pct}" -lt 100 ]; then
            eta="ETA $(format_elapsed $(( (SECONDS - start_time) * (100 - pct) / pct )))"
        fi

        draw_progress "${label}" "${pct}" "${elapsed}" "${SPINNER[${spin_idx}]}" "${eta}"
        spin_idx=$(( (spin_idx + 1) % spin_count ))
        sleep 0.5
    done

    wait "${cmd_pid}"
    BUILD_CHILD_PID=""
    local exit_code=$?
    set -e

    local elapsed
    elapsed="$(format_elapsed $(( SECONDS - start_time )))"

    if [ "${exit_code}" -eq 0 ]; then
        if [ -n "${install_label}" ]; then
            if [ "${install_started}" -eq 0 ]; then
                print_completed "${label}" "built"
                record_stage "${label}" "OK" "${elapsed}"
            fi
            print_completed "${install_label}" "installed in ${elapsed}"
            record_stage "${install_label}" "OK" "${elapsed}"
        else
            print_completed "${label}" "done in ${elapsed}"
            record_stage "${label}" "OK" "${elapsed}"
        fi
        if [ "${KEEP_LOGS}" != "1" ]; then
            rm -f "${log_file}"
        fi
    else
        printf '\r%s%s %s✖ FAILED%s\n' \
            "${C_CLEAR}" "$(ui_stage_label "${label}")" "${C_RED}${C_BOLD}" "${C_RESET}"
        record_stage "${label}" "FAILED" "${elapsed}"
        printf '\n%s\n' "${C_RED}${C_BOLD}━━━ Build Log (${label}) ━━━${C_RESET}" >&2
        if [ "${LOG_TAIL_LINES}" = "0" ]; then
            highlight_log < "${log_file}"
        else
            tail -n "${LOG_TAIL_LINES}" "${log_file}" | highlight_log
        fi
        printf '%s\n' "${C_RED}${C_BOLD}━━━ End of log ━━━${C_RESET}" >&2
        printf '  %sFull log: %s%s\n' "${C_DIM}" "${log_file}" "${C_RESET}" >&2
        exit "${exit_code}"
    fi
}

# ==============================================================================
# 4B. SAFE CLEANUP OF PREVIOUS INSTALLATION
# ==============================================================================
cleanup_previous_install() {
    local target_name="$1"
    shift
    local install_dir="${PREFIX_BASE}/${target_name}"

    if [ -z "${PREFIX_BASE}" ] || [ "${PREFIX_BASE}" = "/" ]; then
        printf '%sError:%s Refusing to clean unsafe PREFIX_BASE=%s%s%s\n' \
            "${C_RED}${C_BOLD}" "${C_RESET}" "${C_YELLOW}" "${PREFIX_BASE}" "${C_RESET}" >&2
        exit 1
    fi

    if [ -d "${install_dir}" ]; then
        ${SUDO} rm -rf "${install_dir}"
    fi

    if [ -n "${BIN_DIR}" ] && [ "${BIN_DIR}" != "/" ]; then
        for bin_name in "$@"; do
            if [ -L "${BIN_DIR}/${bin_name}" ] || [ -e "${BIN_DIR}/${bin_name}" ]; then
                ${SUDO} rm -f "${BIN_DIR}/${bin_name}"
            fi
        done
    fi
}

# ==============================================================================
# 5. CHECK & INSTALL BUILD DEPENDENCIES
# ==============================================================================
check_and_install_dependencies() {
    ui_label "Checking for Build Dependencies"

    if [ "${INSTALL_DEPS}" != "1" ]; then
        printf ' %s %s\n' "$(ui_skipped)" "INSTALL_DEPS=0"
        return 0
    fi

    local missing=()
    for tool in cmake git python3 make; do
        command -v "${tool}" >/dev/null 2>&1 || missing+=("${tool}")
    done

    if [ "${OS_NAME}" = "DragonFly" ]; then
        [ -x "/usr/local/bin/gcc13" ] || missing+=("gcc13")
    elif [ "${USE_GCC_TOOLCHAIN}" -eq 1 ]; then
        command -v gcc >/dev/null 2>&1 || missing+=("gcc")
    else
        command -v clang >/dev/null 2>&1 || missing+=("clang")
        command -v lld >/dev/null 2>&1 || missing+=("lld")
    fi

    if [ ! -f /usr/include/openssl/ssl.h ] && [ ! -f /usr/local/include/openssl/ssl.h ] && [ ! -f /opt/homebrew/opt/openssl@3/include/openssl/ssl.h ]; then
        missing+=("openssl-dev")
    fi
    if [ ! -f /usr/include/zlib.h ] && [ ! -f /usr/local/include/zlib.h ]; then
        missing+=("zlib-dev")
    fi

    if [ "${#missing[@]}" -eq 0 ]; then
        printf ' %s %s\n' "$(ui_found)" "All build tools & headers present"
        return 0
    fi

    printf ' %s %s %s\n' "$(ui_missing)" "Installing:" "${missing[*]}"

    case "${OS_NAME}" in
        Linux)
            case "${DISTRO_ID}" in
                debian|ubuntu|linuxmint|pop|raspbian)
                    run_with_progress "Installing APT Build Packages" \
                        bash -c "${SUDO} apt-get update -qq && ${SUDO} DEBIAN_FRONTEND=noninteractive apt-get install -y -qq build-essential clang cmake git lld llvm libssl-dev python3 zlib1g-dev"
                    ;;
                fedora|fedora-asahi-remix|rhel|centos|rocky|almalinux)
                    run_with_progress "Installing DNF Build Packages" \
                        ${SUDO} dnf install -y -q clang cmake compiler-rt gcc gcc-c++ git lld llvm make openssl-devel python3 zlib-devel
                    ;;
                arch|manjaro|endeavouros)
                    run_with_progress "Installing Pacman Build Packages" \
                        ${SUDO} pacman -S --needed --noconfirm base-devel clang cmake compiler-rt git lld llvm openssl python zlib
                    ;;
                alpine)
                    run_with_progress "Installing APK Build Packages" \
                        ${SUDO} apk add --no-cache build-base clang cmake compiler-rt git lld llvm openssl-dev python3 zlib-dev
                    ;;
                opensuse*|sles)
                    run_with_progress "Installing Zypper Build Packages" \
                        ${SUDO} zypper install -y clang cmake compiler-rt gcc gcc-c++ git lld llvm make libopenssl-devel python3 zlib-devel
                    ;;
                *)
                    printf '%s %s %s\n' "$(ui_label "Installing Build Packages")" "$(ui_failed)" \
                        "Unrecognized distro (${DISTRO_ID:-unknown}); install: ${missing[*]}" >&2
                    exit 1
                    ;;
            esac
            ;;
        FreeBSD)
            run_with_progress "Installing PKG Build Packages" \
                ${SUDO} pkg install -y cmake git gmake llvm openssl python3
            ;;
        OpenBSD)
            run_with_progress "Installing OpenBSD Build Packages" \
                ${SUDO} pkg_add -I cmake git gmake llvm python3
            ;;
        DragonFly)
            run_with_progress "Installing DragonFly Build Packages" \
                ${SUDO} pkg install -y cmake git gmake gcc13 openssl python3
            ;;
        Darwin)
            if command -v brew >/dev/null 2>&1; then
                run_with_progress "Installing Homebrew Build Packages" \
                    brew install cmake llvm openssl@3
            else
                printf '%s %s %s\n' "$(ui_label "Installing Build Packages")" "$(ui_failed)" \
                    "Homebrew not found; install: ${missing[*]}" >&2
                exit 1
            fi
            ;;
    esac
}

check_and_install_dependencies

# ==============================================================================
# 5B. ACCELERATION DETECTION (Ninja / ccache / lld / selective targets)
# ==============================================================================
GENERATOR_NAME="Unix Makefiles"
NINJA_VERSION=""
if [ "${USE_NINJA}" != "0" ] && command -v ninja >/dev/null 2>&1; then
    GENERATOR_NAME="Ninja"
    NINJA_VERSION="$(ninja --version 2>/dev/null || printf '?')"
fi

CCACHE_BIN=""
CCACHE_VERSION=""
CCACHE_MASQ=""
if [ "${USE_CCACHE}" != "0" ] && command -v ccache >/dev/null 2>&1; then
    CCACHE_BIN="$(command -v ccache)"
    CCACHE_VERSION="$(${CCACHE_BIN} --version 2>/dev/null | head -n 1 | awk '{print $3}')"
    for _ccache_dir in /usr/lib/ccache /usr/local/lib/ccache \
                      /opt/homebrew/opt/ccache/libexec /usr/local/opt/ccache/libexec; do
        if [ -x "${_ccache_dir}/clang" ] || [ -x "${_ccache_dir}/gcc" ]; then
            CCACHE_MASQ="${_ccache_dir}"
            break
        fi
    done
fi

USE_LLD_RESOLVED=0
if [ "${USE_LLD}" != "0" ] && [ "${OS_NAME}" = "Linux" ] \
   && [ "${USE_GCC_TOOLCHAIN}" -eq 0 ] \
   && { command -v ld.lld >/dev/null 2>&1 || command -v lld >/dev/null 2>&1; }; then
    USE_LLD_RESOLVED=1
fi

# Always pass these explicitly (including empty values) so a cached launcher
# or linker flag from an earlier run with different knobs cannot linger.
if [ -n "${CCACHE_BIN}" ]; then
    CCACHE_CMAKE_ARGS=(
        "-DCMAKE_C_COMPILER_LAUNCHER=${CCACHE_BIN}"
        "-DCMAKE_CXX_COMPILER_LAUNCHER=${CCACHE_BIN}"
    )
else
    CCACHE_CMAKE_ARGS=(
        "-DCMAKE_C_COMPILER_LAUNCHER="
        "-DCMAKE_CXX_COMPILER_LAUNCHER="
    )
fi
if [ "${USE_LLD_RESOLVED}" -eq 1 ]; then
    CONFIG_CMAKE_ARGS+=(
        "-DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld"
        "-DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld"
    )
else
    CONFIG_CMAKE_ARGS+=(
        "-DCMAKE_EXE_LINKER_FLAGS="
        "-DCMAKE_SHARED_LINKER_FLAGS="
    )
fi

if [ "${BUILD_ONLY_INSTALL}" = "0" ]; then
    BUILD_ONLY_INSTALL_RESOLVED=0
elif [ "${BUILD_ONLY_INSTALL}" = "auto" ] && [ "${RUN_TESTS}" = "1" ]; then
    BUILD_ONLY_INSTALL_RESOLVED=0
else
    BUILD_ONLY_INSTALL_RESOLVED=1
fi
if [ "${RUN_TESTS}" = "1" ] && [ "${BUILD_ONLY_INSTALL_RESOLVED}" -eq 1 ]; then
    printf 'Note: RUN_TESTS=1 needs the test binaries; forcing a full ALL build.\n'
    BUILD_ONLY_INSTALL_RESOLVED=0
fi

print_section "Build Acceleration"
if [ "${GENERATOR_NAME}" = "Ninja" ]; then
    ACCEL_GENERATOR="Ninja ${NINJA_VERSION}"
elif [ "${USE_NINJA}" = "0" ]; then
    ACCEL_GENERATOR="Unix Makefiles (USE_NINJA=0)"
else
    ACCEL_GENERATOR="Unix Makefiles (ninja not installed)"
fi
if [ -n "${CCACHE_BIN}" ]; then
    ACCEL_CCACHE="ccache ${CCACHE_VERSION} (ponyc builds"
    if [ -n "${CCACHE_MASQ}" ]; then
        ACCEL_CCACHE="${ACCEL_CCACHE}, LLVM on first configure)"
    else
        ACCEL_CCACHE="${ACCEL_CCACHE})"
    fi
elif [ "${USE_CCACHE}" = "0" ]; then
    ACCEL_CCACHE="disabled (USE_CCACHE=0)"
else
    ACCEL_CCACHE="not installed"
fi
if [ "${USE_LLD_RESOLVED}" -eq 1 ]; then
    ACCEL_LINKER="lld (-fuse-ld=lld)"
elif [ "${USE_LLD}" = "0" ]; then
    ACCEL_LINKER="system default (USE_LLD=0)"
else
    ACCEL_LINKER="system default"
fi
printf '  %s•%s %-12s %s\n' "${C_TEAL}" "${C_RESET}" "Generator" "${ACCEL_GENERATOR}"
printf '  %s•%s %-12s %s\n' "${C_TEAL}" "${C_RESET}" "Caching" "${ACCEL_CCACHE}"
printf '  %s•%s %-12s %s\n' "${C_TEAL}" "${C_RESET}" "Linker" "${ACCEL_LINKER}"
if [ "${BUILD_ONLY_INSTALL_RESOLVED}" -eq 1 ]; then
    printf '  %s•%s %-12s %s\n' "${C_TEAL}" "${C_RESET}" "Targets" \
        "install-only (tests/benchmarks skipped)"
else
    printf '  %s•%s %-12s %s\n' "${C_TEAL}" "${C_RESET}" "Targets" \
        "full ALL (test binaries included)"
fi
printf '  %s•%s %-12s %s\n' "${C_TEAL}" "${C_RESET}" "Rebuilds" \
    "$(if [ "${CLEAN_BUILD}" = "1" ]; then printf 'clean (CLEAN_BUILD=1)'; else printf 'incremental per-toolchain build dirs'; fi)"
printf '  %s•%s %-12s %s\n' "${C_TEAL}" "${C_RESET}" "Jobs" "${JOBS}"

# ==============================================================================
# 6. CAPABILITY-BASED FEATURE DETECTION & CMAKE SCANNER
# ==============================================================================
if [ "${USE_GCC_TOOLCHAIN}" -eq 0 ] && command -v clang >/dev/null 2>&1; then
    CONFIG_CMAKE_ARGS+=("-DPONY_RUNTIME_BITCODE=ON")
else
    CONFIG_CMAKE_ARGS+=("-DPONY_RUNTIME_BITCODE=OFF")
fi

TEST_DEBUGGER_CMD=""
if [ "${RUN_TESTS}" = "1" ] && [ -x ".ci-scripts/test-debugger.sh" ]; then
    if command -v lldb >/dev/null 2>&1; then
        TEST_DEBUGGER_CMD="$(.ci-scripts/test-debugger.sh lldb)"
    elif command -v gdb >/dev/null 2>&1; then
        TEST_DEBUGGER_CMD="$(.ci-scripts/test-debugger.sh gdb)"
    fi
fi

COMMON_INSTRUMENT_USES="undefined_behavior_sanitizer,coverage,systematic_testing,runtimestats,runtimestats_messages,reach_instrument"
ASAN_EXTRA_USES="address_sanitizer,pool_memalign"

scan_cmake_capabilities() {
    ui_label "Scanning CMake Build Options"

    local known_uses
    known_uses=$(awk '/set\(_pony_known_uses/,/\)/' cmake/PonyUses.cmake | grep -oE '[a-z0-9_]+' | grep -vE '^(set|_pony_known_uses)$' || true)

    local test_suites_count
    test_suites_count=$(find cmake -maxdepth 1 -name 'Test*.cmake' 2>/dev/null | wc -l | tr -d ' ')

    if [ -z "${known_uses}" ]; then
        printf ' %s %s\n' "$(ui_warning)" "Using fallback options"
        return 0
    fi

    local desired_common=(
        "undefined_behavior_sanitizer"
        "coverage"
        "systematic_testing"
        "runtimestats"
        "runtimestats_messages"
        "reach_instrument"
    )

    local active_common=()
    for opt in "${desired_common[@]}"; do
        if printf "%s\n" "${known_uses}" | grep -qx "${opt}"; then
            active_common+=("${opt}")
        fi
    done

    local IFS=","
    COMMON_INSTRUMENT_USES="${active_common[*]}"
    unset IFS

    ASAN_EXTRA_USES="address_sanitizer"
    local total_active=$(( ${#active_common[@]} + 2 ))
    if printf "%s\n" "${known_uses}" | grep -qx "pool_memalign"; then
        ASAN_EXTRA_USES="address_sanitizer,pool_memalign"
        total_active=$(( total_active + 1 ))
    fi

    if [ ! -f "cmake/CheckRuntimeBitcode.cmake" ]; then
        CONFIG_CMAKE_ARGS=("${CONFIG_CMAKE_ARGS[@]/-DPONY_RUNTIME_BITCODE=ON/-DPONY_RUNTIME_BITCODE=OFF}")
    fi

    if [ -f "CMakePresets.json" ] && ! grep -q "\"name\": \"${ACTIVE_PRESET}\"" CMakePresets.json; then
        ACTIVE_PRESET="${BUILD_TYPE}"
    fi

    printf ' %s %s %d uses, %s ctest suites\n' \
        "$(ui_found)" "$(ui_arrow)" "${total_active}" "${test_suites_count}"
}

scan_cmake_capabilities

# ==============================================================================
# 6B. INCREMENTAL BUILD DIRS, TARGET RESOLUTION & CONFIGURE HELPERS
# ==============================================================================
BUILD_DIR_ASAN="build/build_${ACTIVE_PRESET}_asan"
BUILD_DIR_TSAN="build/build_${ACTIVE_PRESET}_tsan"
BUILD_DIR_RELEASE="build/build_${ACTIVE_PRESET}"
mkdir -p "${BUILD_LOG_DIR}"

target_in_help() {
    local target="$1"
    local help_text="$2"
    printf '%s\n' "${help_text}" | grep -qxF "... ${target}" \
        || printf '%s\n' "${help_text}" | grep -qF "${target}:"
}

configure_variant() {
    local dir="$1"
    shift

    if [ "${CLEAN_BUILD}" = "1" ] && [ -d "${dir}" ]; then
        printf 'CLEAN_BUILD=1: removing %s\n' "${dir}"
        rm -rf "${dir}"
    fi

    # New build dirs use the selected generator; existing ones keep the
    # generator they were configured with so their object files stay reusable
    # (use CLEAN_BUILD=1 to switch generators from scratch).
    local dir_generator="${GENERATOR_NAME}"
    if [ -f "${dir}/CMakeCache.txt" ]; then
        local existing_generator
        existing_generator="$(sed -n 's/^CMAKE_GENERATOR:INTERNAL=//p' "${dir}/CMakeCache.txt" | head -n 1)"
        if [ -n "${existing_generator}" ]; then
            dir_generator="${existing_generator}"
        fi
    fi

    cmake --preset "${ACTIVE_PRESET}" -B "${dir}" -G "${dir_generator}" \
        "${CONFIG_CMAKE_ARGS[@]}" "${CCACHE_CMAKE_ARGS[@]}" "$@"
}

# Read a single cached CMake entry (string or internal).
cache_entry() {
    local dir="$1"
    local key="$2"
    sed -n "s/^${key}:[A-Za-z0-9_]*=//p" "${dir}/CMakeCache.txt" 2>/dev/null | head -n 1
}

# Filled by resolve_targets(). Empty means "build the default ALL target".
BUILD_TARGETS=()
CORE_TARGETS=()
TOOL_TARGETS=()
INSTALL_REQUIRED_TARGETS=(
    "ponyc"
    "ponylink"
    "tools.pony-lsp"
    "tools.pony-lint"
    "tools.pony-doc"
    "tools.pony-dep"
    "tools.pony-agent-server"
    "tools.pony-mutate"
)
INSTALL_OPTIONAL_TARGETS=( "libponyrt_bc" "crt_objects" )

resolve_targets() {
    BUILD_TARGETS=()
    CORE_TARGETS=()
    TOOL_TARGETS=()

    if [ "${BUILD_ONLY_INSTALL_RESOLVED}" -ne 1 ]; then
        return 0
    fi

    local dir="$1"
    local help_text
    help_text="$(cmake --build "${dir}" --target help 2>/dev/null || true)"
    [ -n "${help_text}" ] || return 0

    local target
    for target in "${INSTALL_REQUIRED_TARGETS[@]}"; do
        if ! target_in_help "${target}" "${help_text}"; then
            printf 'Target %s not found; falling back to the full ALL build.\n' "${target}"
            return 0
        fi
    done

    CORE_TARGETS=( "ponyc" "ponylink" )
    for target in "${INSTALL_OPTIONAL_TARGETS[@]}"; do
        if target_in_help "${target}" "${help_text}"; then
            CORE_TARGETS+=("${target}")
        fi
    done

    TOOL_TARGETS=(
        "tools.pony-lsp"
        "tools.pony-lint"
        "tools.pony-doc"
        "tools.pony-dep"
        "tools.pony-agent-server"
        "tools.pony-mutate"
    )
    BUILD_TARGETS=( "${CORE_TARGETS[@]}" "${TOOL_TARGETS[@]}" )
}

# ==============================================================================
# 6C. INTERACTIVE BUILD & INSTRUMENTATION SELECTOR
# ==============================================================================
prompt_build_selection() {
    BUILD_ASAN=1
    BUILD_TSAN=1
    BUILD_RELEASE=1

    if [ ! -t 0 ] || [ "${INTERACTIVE:-1}" = "0" ]; then
        return 0
    fi

    ask_yn() {
        printf '   %s?%s %s %s[%sY%s/n]%s ' \
            "${C_CYAN}${C_BOLD}" "${C_RESET}" "$1" \
            "${C_DIM}" "${C_GREEN}${C_BOLD}" "${C_DIM}" "${C_RESET}"
    }

    print_section "Select Toolchains to Build"
    printf '   %s1%s  %sFull Suite%s  %s(ponyc-asan + ponyc-tsan + ponyc + 6 tools)%s  %s[default]%s\n' \
        "${C_GREEN}${C_BOLD}" "${C_RESET}" "${C_BOLD}" "${C_RESET}" "${C_GRAY}" "${C_RESET}" "${C_DIM}" "${C_RESET}"
    printf '   %s2%s  %sCustom Selection%s  %s(choose individual toolchains & instrumentation)%s\n' \
        "${C_CYAN}${C_BOLD}" "${C_RESET}" "${C_BOLD}" "${C_RESET}" "${C_GRAY}" "${C_RESET}"
    printf '\n   %sChoice [1/2]:%s ' "${C_PINK}${C_BOLD}" "${C_RESET}"
    read -r suite_choice

    if [ "${suite_choice}" != "2" ]; then
        printf '\n'
        return 0
    fi

    if [ "${SUPPORTS_SANITIZERS}" -eq 1 ]; then
        ask_yn "Build ponyc-asan (AddressSanitizer + pool_memalign)?"
        read -r ans; [[ "${ans}" =~ ^[Nn]$ ]] && BUILD_ASAN=0

        ask_yn "Build ponyc-tsan (ThreadSanitizer)?"
        read -r ans; [[ "${ans}" =~ ^[Nn]$ ]] && BUILD_TSAN=0
    fi

    ask_yn "Build ponyc (Clean Production Release)?"
    read -r ans; [[ "${ans}" =~ ^[Nn]$ ]] && BUILD_RELEASE=0

    # NOTE: there is no "skip the self-hosted tools" choice. ponyc's install
    # rules install pony-lsp/pony-lint/pony-doc/pony-dep/pony-agent-server/
    # pony-mutate unconditionally, so they must be built for `cmake --install`
    # to succeed (see the note at the start of section 8).

    if [ "${BUILD_ASAN}" -eq 1 ] || [ "${BUILD_TSAN}" -eq 1 ]; then
        print_section "Select Instrumentation Options for Sanitizer Builds"
        local available_opts=(
            "undefined_behavior_sanitizer"
            "coverage"
            "systematic_testing"
            "runtimestats"
            "runtimestats_messages"
            "reach_instrument"
        )
        local selected_opts=()
        for opt in "${available_opts[@]}"; do
            if printf "%s\n" "${COMMON_INSTRUMENT_USES}" | tr ',' '\n' | grep -qx "${opt}"; then
                printf '     %s•%s Enable %-30s %s[%sY%s/n]%s ' \
                    "${C_TEAL}" "${C_RESET}" "${opt}" \
                    "${C_DIM}" "${C_GREEN}${C_BOLD}" "${C_DIM}" "${C_RESET}"
                read -r ans
                if [[ ! "${ans}" =~ ^[Nn]$ ]]; then
                    selected_opts+=("${opt}")
                fi
            fi
        done
        local IFS=","
        COMMON_INSTRUMENT_USES="${selected_opts[*]}"
        unset IFS
    fi
    printf '\n'
}

prompt_build_selection

# Nothing selected: do not spend time building LLVM or anything else.
if { [ "${SUPPORTS_SANITIZERS}" -eq 0 ] || { [ "${BUILD_ASAN}" -eq 0 ] && [ "${BUILD_TSAN}" -eq 0 ]; }; } \
   && [ "${BUILD_RELEASE}" -eq 0 ]; then
    printf '\n%sNo toolchains selected — nothing to build.%s\n' \
        "${C_YELLOW}${C_BOLD}" "${C_RESET}"
    exit 0
fi

# ==============================================================================
# 7. [1/13 - 2/13] VENDORED LLVM & SUPPORT LIBRARIES (ONE-TIME)
# Verify LLVMConfig.cmake actually exists; clean partial build/libs if interrupted.
# ==============================================================================
if [ ! -f "build/libs/lib/cmake/llvm/LLVMConfig.cmake" ]; then
    LIBS_CCACHE_ARGS=()
    LIBS_GENERATOR="${GENERATOR_NAME}"

    if [ -f "build/build_libs/CMakeCache.txt" ]; then
        # Resume the existing build tree: an interrupted LLVM build can hold
        # hours of compiled objects. Keep its original generator/compiler;
        # CMake rejects changing them and ccache wrappers must not be injected
        # into an existing cache.
        LIBS_GENERATOR="$(sed -n 's/^CMAKE_GENERATOR:INTERNAL=//p' build/build_libs/CMakeCache.txt | head -n 1)"
        [ -n "${LIBS_GENERATOR}" ] || LIBS_GENERATOR="${GENERATOR_NAME}"
        printf 'Resuming existing vendored LLVM build (%s)...\n' "${LIBS_GENERATOR}"
    else
        if [ -d "build/libs" ] || [ -d "build/build_libs" ]; then
            run_with_progress "Cleaning incomplete LLVM cache" \
                rm -rf build/libs build/build_libs
        fi
        # Fresh configure: inject ccache masquerade compilers when possible.
        _libs_cc=clang
        _libs_cxx=clang++
        if [ "${USE_GCC_TOOLCHAIN}" -eq 1 ]; then
            _libs_cc=gcc
            _libs_cxx=g++
        fi
        _has_compiler_override=0
        for _arg in "${LIBS_CMAKE_ARGS[@]}"; do
            case "${_arg}" in
                -DCMAKE_C_COMPILER=*|-DCMAKE_CXX_COMPILER=*) _has_compiler_override=1 ;;
            esac
        done
        if [ "${_has_compiler_override}" -eq 0 ] && [ -n "${CCACHE_MASQ}" ] \
           && [ -x "${CCACHE_MASQ}/${_libs_cc}" ] && [ -x "${CCACHE_MASQ}/${_libs_cxx}" ]; then
            LIBS_CCACHE_ARGS=(
                "-DCMAKE_C_COMPILER=${CCACHE_MASQ}/${_libs_cc}"
                "-DCMAKE_CXX_COMPILER=${CCACHE_MASQ}/${_libs_cxx}"
            )
        fi
    fi
    LIBS_ENV=( "CMAKE_GENERATOR=${LIBS_GENERATOR}" )

    LIBS_CMD=(
        env "${LIBS_ENV[@]}" cmake -DJOBS="${JOBS}"
        "${LIBS_CMAKE_ARGS[@]}" "${LIBS_CCACHE_ARGS[@]}" -P lib/build-libs.cmake
    )
    if [ "${LIBS_GENERATOR}" = "Ninja" ]; then
        run_with_progress "[1/13] Building vendored LLVM" \
            --install-label "[2/13] Installing vendored LLVM" \
            "${LIBS_CMD[@]}"
    else
        # Make percentages are per directory, so the real install phase cannot
        # be detected reliably from the log; use one combined stage.
        run_with_progress "[1/13] Vendored LLVM (build+install)" \
            "${LIBS_CMD[@]}"
    fi
else
    print_completed "[1/13] Building vendored LLVM" "cached"
    record_stage "[1/13] Building vendored LLVM" "cached" "0s"
    print_completed "[2/13] Installing vendored LLVM" "cached"
    record_stage "[2/13] Installing vendored LLVM" "cached" "0s"
fi

# ==============================================================================
# 8. [3/13 - 5/13] BUILD 1: ponyc-asan (ASan + pool_memalign + UBSan + Instrumentation)
# ==============================================================================
# INSTALL PREREQUISITES (ponyc 0.78.x):
# CMakeLists.txt has an unconditional
#     install(TARGETS ponyc ponylink ...)
#     install(PROGRAMS <out>/pony-lsp ... <out>/pony-mutate ...)
# `ponylink` is a real target and the six tools are custom targets built under
# ALL. A `--target ponyc` build leaves them missing and `cmake --install` aborts
# with: file INSTALL cannot find ".../ponylink". The build steps below
# therefore always produce that install set (and, when BUILD_ONLY_INSTALL is
# on, skip the unit-test/benchmark executables that are also under ALL).
if [ "${SUPPORTS_SANITIZERS}" -eq 1 ] && [ "${BUILD_ASAN}" -eq 1 ]; then
    ASAN_USES="${ASAN_EXTRA_USES},${COMMON_INSTRUMENT_USES}"
    # Makefiles do not track compile-flag changes, so wipe a Makefile-configured
    # dir if the instrumentation selection changed since the last run.
    if [ -f "${BUILD_DIR_ASAN}/CMakeCache.txt" ]; then
        _cached_uses="$(cache_entry "${BUILD_DIR_ASAN}" PONY_USES)"
        _cached_gen="$(cache_entry "${BUILD_DIR_ASAN}" CMAKE_GENERATOR)"
        if [ -n "${_cached_uses}" ] && [ "${_cached_uses}" != "${ASAN_USES}" ] \
           && [ "${_cached_gen}" = "Unix Makefiles" ]; then
            printf 'Instrumentation changed; clearing %s (Makefile generator).\n' "${BUILD_DIR_ASAN}"
            rm -rf "${BUILD_DIR_ASAN}"
        fi
    fi

    run_with_progress "[3/13] Configuring ponyc-asan" \
        configure_variant "${BUILD_DIR_ASAN}" \
            -DPONY_USE_LTO=OFF \
            -DPONY_USES="${ASAN_USES}"

    resolve_targets "${BUILD_DIR_ASAN}"
    asan_target_args=()
    if [ "${#BUILD_TARGETS[@]}" -gt 0 ]; then
        asan_target_args=( --target "${BUILD_TARGETS[@]}" )
    fi

    run_with_progress "[4/13] Compiling ponyc-asan (+ tools)" \
        env ASAN_OPTIONS="${ASAN_BUILD_ENV}" \
            cmake --build "${BUILD_DIR_ASAN}" "${asan_target_args[@]}" --parallel "${JOBS}"

    if [ "${RUN_TESTS}" = "1" ]; then
        run_with_progress "[4/13] Testing ponyc-asan (ci-core)" \
            env ASAN_OPTIONS="${ASAN_BUILD_ENV}" PONY_TEST_DEBUGGER="${TEST_DEBUGGER_CMD}" \
                ctest --test-dir "${BUILD_DIR_ASAN}" -L ci-core --output-on-failure
    fi

    cleanup_previous_install "ponyc-asan" "ponyc-asan"
    run_with_progress "[5/13] Installing ponyc-asan" \
        bash -c "${SUDO} cmake --install '${BUILD_DIR_ASAN}' --prefix '${PREFIX_BASE}/ponyc-asan' && [ -n '${BIN_DIR}' ] && ${SUDO} mkdir -p '${BIN_DIR}' && ${SUDO} ln -sf '${PREFIX_BASE}/ponyc-asan/bin/ponyc' '${BIN_DIR}/ponyc-asan'"
elif [ "${SUPPORTS_SANITIZERS}" -eq 0 ]; then
    print_skipped "[3/13 - 5/13] ponyc-asan" "Sanitizers unsupported on ${OS_NAME}"
else
    print_skipped "[3/13 - 5/13] ponyc-asan" "Deselected by user"
fi

# ==============================================================================
# 9. [6/13 - 8/13] BUILD 2: ponyc-tsan (TSan + UBSan + Instrumentation)
# ==============================================================================
if [ "${SUPPORTS_SANITIZERS}" -eq 1 ] && [ "${BUILD_TSAN}" -eq 1 ]; then
    TSAN_USES="thread_sanitizer,${COMMON_INSTRUMENT_USES}"
    if [ -f "${BUILD_DIR_TSAN}/CMakeCache.txt" ]; then
        _cached_uses="$(cache_entry "${BUILD_DIR_TSAN}" PONY_USES)"
        _cached_gen="$(cache_entry "${BUILD_DIR_TSAN}" CMAKE_GENERATOR)"
        if [ -n "${_cached_uses}" ] && [ "${_cached_uses}" != "${TSAN_USES}" ] \
           && [ "${_cached_gen}" = "Unix Makefiles" ]; then
            printf 'Instrumentation changed; clearing %s (Makefile generator).\n' "${BUILD_DIR_TSAN}"
            rm -rf "${BUILD_DIR_TSAN}"
        fi
    fi

    run_with_progress "[6/13] Configuring ponyc-tsan" \
        configure_variant "${BUILD_DIR_TSAN}" \
            -DPONY_USE_LTO=OFF \
            -DPONY_USES="${TSAN_USES}"

    resolve_targets "${BUILD_DIR_TSAN}"
    tsan_target_args=()
    if [ "${#BUILD_TARGETS[@]}" -gt 0 ]; then
        tsan_target_args=( --target "${BUILD_TARGETS[@]}" )
    fi

    run_with_progress "[7/13] Compiling ponyc-tsan (+ tools)" \
        cmake --build "${BUILD_DIR_TSAN}" "${tsan_target_args[@]}" --parallel "${JOBS}"

    if [ "${RUN_TESTS}" = "1" ]; then
        run_with_progress "[7/13] Testing ponyc-tsan (ci-core)" \
            env PONY_TEST_DEBUGGER="${TEST_DEBUGGER_CMD}" \
                ctest --test-dir "${BUILD_DIR_TSAN}" -L ci-core --output-on-failure
    fi

    cleanup_previous_install "ponyc-tsan" "ponyc-tsan"
    run_with_progress "[8/13] Installing ponyc-tsan" \
        bash -c "${SUDO} cmake --install '${BUILD_DIR_TSAN}' --prefix '${PREFIX_BASE}/ponyc-tsan' && [ -n '${BIN_DIR}' ] && ${SUDO} ln -sf '${PREFIX_BASE}/ponyc-tsan/bin/ponyc' '${BIN_DIR}/ponyc-tsan'"
elif [ "${SUPPORTS_SANITIZERS}" -eq 0 ]; then
    print_skipped "[6/13 - 8/13] ponyc-tsan" "Sanitizers unsupported on ${OS_NAME}"
else
    print_skipped "[6/13 - 8/13] ponyc-tsan" "Deselected by user"
fi

# ==============================================================================
# 10. [9/13 - 13/13] BUILD 3: ponyc + Self-Hosted Tools
# ==============================================================================
if [ "${BUILD_RELEASE}" -eq 1 ]; then
    RELEASE_BUILD_DIR="${BUILD_DIR_RELEASE}"
    if [ -f "${BUILD_DIR_RELEASE}/CMakeCache.txt" ] \
       && [ -n "$(cache_entry "${BUILD_DIR_RELEASE}" PONY_USES)" ]; then
        # The conventional preset dir still holds a sanitizer configuration
        # (e.g. an interrupted colour-script run). Do not mix object files;
        # use a pro-owned release dir instead.
        RELEASE_BUILD_DIR="build/build_${ACTIVE_PRESET}_release"
        printf 'Existing %s holds a sanitizer build; using %s for release.\n' \
            "${BUILD_DIR_RELEASE}" "${RELEASE_BUILD_DIR}"
        if [ -f "${RELEASE_BUILD_DIR}/CMakeCache.txt" ] \
           && [ -n "$(cache_entry "${RELEASE_BUILD_DIR}" PONY_USES)" ]; then
            rm -rf "${RELEASE_BUILD_DIR}"
        fi
    fi

    RELEASE_LTO_ARGS=()
    RELEASE_BUILD_ENV=()
    if [ "${FORCE_LTO_OFF}" -eq 1 ]; then
        RELEASE_LTO_ARGS+=("-DPONY_USE_LTO=OFF")
    else
        RELEASE_BUILD_ENV+=("PONY_THIN_LTO=1")
    fi

    run_with_progress "[9/13] Configuring ponyc (Release)" \
        configure_variant "${RELEASE_BUILD_DIR}" "${RELEASE_LTO_ARGS[@]}"

    resolve_targets "${RELEASE_BUILD_DIR}"
    release_core_args=()
    release_tool_args=()
    if [ "${#BUILD_TARGETS[@]}" -gt 0 ]; then
        release_core_args=( --target "${CORE_TARGETS[@]}" )
        release_tool_args=( --target "${TOOL_TARGETS[@]}" )
    fi

    # PONY_THIN_LTO only affects the self-hosted tool compiles, so applying it
    # to the whole invocation is harmless and keeps the ALL fallback fast.
    run_with_progress "[10/13] Compiling ponyc (Release)" \
        env "${RELEASE_BUILD_ENV[@]}" \
            cmake --build "${RELEASE_BUILD_DIR}" "${release_core_args[@]}" --parallel "${JOBS}"

    if [ "${#release_tool_args[@]}" -gt 0 ]; then
        run_with_progress "[11/13] Compiling self-hosted tools (6)" \
            env "${RELEASE_BUILD_ENV[@]}" \
                cmake --build "${RELEASE_BUILD_DIR}" "${release_tool_args[@]}" --parallel "${JOBS}"
    else
        print_completed "[11/13] Compiling self-hosted tools (6)" "built with ALL"
        record_stage "[11/13] Compiling self-hosted tools (6)" "OK" "0s"
    fi

    if [ "${RUN_TESTS}" = "1" ]; then
        run_with_progress "[11/13] Testing ponyc & tools (ci-core)" \
            env PONY_TEST_DEBUGGER="${TEST_DEBUGGER_CMD}" \
                ctest --test-dir "${RELEASE_BUILD_DIR}" -L ci-core --output-on-failure
    fi

    cleanup_previous_install "ponyc" "ponyc" "pony-lsp" "pony-lint" "pony-doc" "pony-dep" "pony-agent-server" "pony-mutate"
    run_with_progress "[12/13] Installing ponyc & tools" \
        ${SUDO} cmake --install "${RELEASE_BUILD_DIR}" --prefix "${PREFIX_BASE}/ponyc"

    if [ -n "${BIN_DIR}" ]; then
        run_with_progress "[13/13] Symlinking binaries" \
            bash -c "${SUDO} mkdir -p '${BIN_DIR}' && for tool in ponyc pony-lsp pony-lint pony-doc pony-dep pony-agent-server pony-mutate; do if [ -x '${PREFIX_BASE}/ponyc/bin/'\"\${tool}\" ]; then ${SUDO} ln -sf '${PREFIX_BASE}/ponyc/bin/'\"\${tool}\" '${BIN_DIR}/'\"\${tool}\"; fi; done"
    else
        print_skipped "[13/13] Symlinking binaries" "BIN_DIR is empty"
    fi
else
    print_skipped "[9/13 - 13/13] ponyc (Release)" "Deselected by user"
fi


print_footer
