#!/bin/sh
# Tess toolchain installer (`tessup`)
# Usage:
#   curl -fsSL https://tess-lang.dev/install.sh | sh
#   curl -fsSL https://tess-lang.dev/install.sh | sh -s -- --no-modify-path

set -eu

SELF_REPO="${TESSUP_SELF_REPO:-tess-lang/tessup}"
REPO="${TESSUP_REPO:-tess-lang/tess}"
TESSUP_HOME="${TESSUP_HOME:-$HOME/.tess}"
TOOLCHAIN="${TESSUP_TOOLCHAIN:-latest}"
NO_MODIFY_PATH="${TESSUP_NO_MODIFY_PATH:-0}"
NO_INSTALL="${TESSUP_NO_INSTALL:-0}"
DIST_SERVER="${TESSUP_DIST_SERVER:-}"

while [ $# -gt 0 ]; do
    case "$1" in
        --no-modify-path)
            NO_MODIFY_PATH=1
            shift
            ;;
        --no-install)
            NO_INSTALL=1
            shift
            ;;
        --version)
            if [ $# -lt 2 ]; then
                echo "error: --version requires a value" >&2
                exit 2
            fi
            TOOLCHAIN="$2"
            shift 2
            ;;
        --version=*)
            TOOLCHAIN="${1#--version=}"
            shift
            ;;
        -h|--help)
            cat <<'EOF'
Tess toolchain installer (tessup)

Usage:
  curl -fsSL https://tess-lang.dev/install.sh | sh
  curl -fsSL https://tess-lang.dev/install.sh | sh -s -- [options]

Options:
  --version <ver>     Toolchain to install after setup (default: latest)
  --no-install        Install tessup only without downloading a compiler toolchain
  --no-modify-path    Do not edit shell profile files
  -h, --help          Show this help message

Environment:
  TESSUP_HOME         Installation root (default: ~/.tess)
  TESSUP_TOOLCHAIN    Default toolchain to install (default: latest)
  TESSUP_REPO         Compiler GitHub repository (default: tess-lang/tess)
  TESSUP_SELF_REPO    tessup GitHub repository (default: tess-lang/tessup)
  TESSUP_DIST_SERVER  Custom release download base URL
EOF
            exit 0
            ;;
        *)
            echo "error: unknown option '$1'" >&2
            exit 2
            ;;
    esac
done

need_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        echo "error: required command '$1' not found on PATH" >&2
        exit 1
    fi
}

need_cmd curl
need_cmd uname
need_cmd mktemp

detect_platform() {
    os_raw="$(uname -s)"
    arch_raw="$(uname -m)"

    case "$os_raw" in
        Linux)  os="linux" ;;
        Darwin) os="macos" ;;
        *)
            echo "error: unsupported OS '$os_raw' (use install.ps1 on Windows)" >&2
            exit 1
            ;;
    esac

    case "$arch_raw" in
        x86_64|amd64)   arch="x86_64" ;;
        aarch64|arm64)  arch="aarch64" ;;
        *)
            echo "error: prebuilt binaries are not published for '${os}-${arch_raw}'; bootstrap from source via https://github.com/tess-lang/stage0" >&2
            exit 1
            ;;
    esac

    if [ "$os" = "macos" ] && [ "$arch" = "x86_64" ]; then
        echo "error: prebuilt macOS x86_64 binaries are not published yet; bootstrap from source via https://github.com/tess-lang/stage0" >&2
        exit 1
    fi

    echo "${os}-${arch}"
}

verify_sha256() {
    file="$1"
    sha_file="$2"
    expected="$(head -n 1 "$sha_file" | awk '{print tolower($1)}')"
    if [ "${#expected}" -ne 64 ]; then
        echo "error: malformed SHA-256 checksum file" >&2
        exit 1
    fi
    case "$expected" in
        *[!0-9a-f]*)
            echo "error: malformed SHA-256 checksum file (non-hex character)" >&2
            exit 1
            ;;
    esac
    if command -v sha256sum >/dev/null 2>&1; then
        actual="$(sha256sum "$file" | awk '{print tolower($1)}')"
    elif command -v shasum >/dev/null 2>&1; then
        actual="$(shasum -a 256 "$file" | awk '{print tolower($1)}')"
    else
        echo "error: neither sha256sum nor shasum found on PATH" >&2
        exit 1
    fi
    if [ "$expected" != "$actual" ]; then
        echo "error: SHA-256 checksum mismatch for $file" >&2
        echo "  expected: $expected" >&2
        echo "  actual:   $actual" >&2
        exit 1
    fi
}

resolve_latest_tag() {
    if [ -n "$DIST_SERVER" ]; then
        meta_url="${DIST_SERVER%/}/latest.json"
        body="$(curl -fsSL --retry 3 -H "Accept: application/vnd.github+json" -H "User-Agent: tessup-installer" -- "$meta_url")"
    else
        meta_url="https://api.github.com/repos/${SELF_REPO}/releases/latest"
        if [ -n "${GITHUB_TOKEN:-}" ]; then
            body="$(printf 'header = "Authorization: Bearer %s"\n' "$GITHUB_TOKEN" | curl -fsSL --retry 3 -H "Accept: application/vnd.github+json" -H "User-Agent: tessup-installer" -K - -- "$meta_url")"
        else
            body="$(curl -fsSL --retry 3 -H "Accept: application/vnd.github+json" -H "User-Agent: tessup-installer" -- "$meta_url")"
        fi
    fi
    tag="$(printf '%s' "$body" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
    if [ -z "$tag" ]; then
        echo "error: failed to determine latest release tag from $meta_url" >&2
        exit 1
    fi
    printf '%s' "$tag"
}

append_path_line() {
    profile="$1"
    line="$2"
    if [ -f "$profile" ] && grep -F "$line" "$profile" >/dev/null 2>&1; then
        return 0
    fi
    mkdir -p "$(dirname "$profile")"
    printf '\n# Tess toolchain\n%s\n' "$line" >> "$profile"
}

TRIPLE="$(detect_platform)"
TAG="${TESSUP_VERSION:-}"
if [ -z "$TAG" ]; then
    TAG="$(resolve_latest_tag)"
fi

ASSET="tessup-${TRIPLE}"
if [ -n "$DIST_SERVER" ]; then
    BASE_URL="${DIST_SERVER%/}/${TAG}"
else
    BASE_URL="https://github.com/${SELF_REPO}/releases/download/${TAG}"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM

echo "info: downloading ${ASSET} (${TAG})"
curl -fsSL --retry 3 -H "User-Agent: tessup-installer" -o "${TMP_DIR}/${ASSET}" -- "${BASE_URL}/${ASSET}"
curl -fsSL --retry 3 -H "User-Agent: tessup-installer" -o "${TMP_DIR}/${ASSET}.sha256" -- "${BASE_URL}/${ASSET}.sha256"

echo "info: verifying SHA-256 checksum"
verify_sha256 "${TMP_DIR}/${ASSET}" "${TMP_DIR}/${ASSET}.sha256"

mkdir -p "${TESSUP_HOME}/bin" "${TESSUP_HOME}/toolchains" "${TESSUP_HOME}/tmp"
chmod +x "${TMP_DIR}/${ASSET}"
mv "${TMP_DIR}/${ASSET}" "${TESSUP_HOME}/bin/tessup"

export TESSUP_HOME
export TESSUP_REPO="$REPO"
export TESSUP_SELF_REPO="$SELF_REPO"
"${TESSUP_HOME}/bin/tessup" setup

if [ "$NO_INSTALL" != "1" ]; then
    "${TESSUP_HOME}/bin/tessup" install "$TOOLCHAIN" --default
fi

if [ "$NO_MODIFY_PATH" != "1" ]; then
    ESC_HOME="$(printf '%s' "$TESSUP_HOME" | sed 's/["\\$`]/\\&/g')"
    PATH_LINE="export PATH=\"${ESC_HOME}/bin:\$PATH\""
    case "$(basename "${SHELL:-sh}")" in
        zsh)
            append_path_line "${ZDOTDIR:-$HOME}/.zshrc" "$PATH_LINE"
            ;;
        bash)
            if [ "$(uname -s)" = "Darwin" ]; then
                append_path_line "$HOME/.bash_profile" "$PATH_LINE"
            else
                append_path_line "$HOME/.bashrc" "$PATH_LINE"
            fi
            ;;
        fish)
            FISH_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/fish/conf.d/tess.fish"
            FISH_LINE="fish_add_path \"${ESC_HOME}/bin\""
            append_path_line "$FISH_CONF" "$FISH_LINE"
            ;;
        *)
            append_path_line "$HOME/.profile" "$PATH_LINE"
            ;;
    esac
fi

cat <<EOF

Tess toolchain installed to ${TESSUP_HOME}

To get started in your current shell, run:
  export PATH="${TESSUP_HOME}/bin:\$PATH"

Then verify with:
  tess version
  tessup show
EOF
