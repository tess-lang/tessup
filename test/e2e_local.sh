#!/bin/sh
# End-to-end local test for tessup & scripts/install.sh using TESSUP_DIST_SERVER=file://...
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TESSUP_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TESSUP_BIN="${1:-$TESSUP_ROOT/tess-out/tessup}"

if [ ! -x "$TESSUP_BIN" ]; then
    echo "error: tessup binary not found or not executable at: $TESSUP_BIN" >&2
    exit 2
fi
TESSUP_BIN="$(cd "$(dirname "$TESSUP_BIN")" && pwd)/$(basename "$TESSUP_BIN")"

os_raw="$(uname -s)"
arch_raw="$(uname -m)"
case "$os_raw" in
    Linux)  os="linux" ;;
    Darwin) os="macos" ;;
    *)      echo "skip: e2e_local.sh is for POSIX hosts ($os_raw)"; exit 0 ;;
esac
case "$arch_raw" in
    x86_64|amd64)  arch="x86_64" ;;
    aarch64|arm64) arch="aarch64" ;;
    *)             echo "skip: unsupported arch ($arch_raw)"; exit 0 ;;
esac
TRIPLE="${os}-${arch}"

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM
cd "$TMP"

DIST="$TMP/dist"
HOME_DIR="$TMP/tess_home"
mkdir -p "$DIST/v0.1.0" "$DIST/v0.2.0"

# 1. Stage fake compiler release archive v0.1.0 + v0.2.0 and tessup binary
make_fake_release() {
    ver="$1"
    stage="$TMP/stage_${ver}"
    mkdir -p "$stage/bin" "$stage/base"
    cat > "$stage/bin/tess" <<EOF
#!/bin/sh
if [ "\${1:-}" = "version" ]; then
    echo "tess ${ver#v} (fake)"
    exit 0
fi
echo "fake-tess-${ver}: \$*"
EOF
    chmod +x "$stage/bin/tess"
    printf ';; fake base library\n' > "$stage/base/io.tess"
    archive="$DIST/${ver}/tess-${ver}-${TRIPLE}.tar.gz"
    tar -C "$stage" -czf "$archive" bin base
    printf '%s  tess-%s-%s.tar.gz\n' "$(sha256_file "$archive")" "$ver" "$TRIPLE" > "${archive}.sha256"

    cp "$TESSUP_BIN" "$DIST/${ver}/tessup-${TRIPLE}"
    printf '%s  tessup-%s\n' "$(sha256_file "$DIST/${ver}/tessup-${TRIPLE}")" "$TRIPLE" > "$DIST/${ver}/tessup-${TRIPLE}.sha256"
}

make_fake_release "v0.1.0"
make_fake_release "v0.2.0"
printf '{"tag_name":"v0.1.0"}\n' > "$DIST/latest.json"

# 2. Exercise scripts/install.sh with local file:// dist server
echo "[e2e] install.sh --no-modify-path"
TESSUP_HOME="$HOME_DIR" \
TESSUP_DIST_SERVER="file://$DIST" \
sh "$TESSUP_ROOT/scripts/install.sh" --no-modify-path

# 3. Verify proxy `tess version`, `tessup list`, `tessup show`, `tessup default`
echo "[e2e] proxy + list + show + default"
ver_out="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" version)"
case "$ver_out" in
    *"tess 0.1.0"*) ;;
    *) echo "FAIL: expected tess 0.1.0, got: $ver_out" >&2; exit 1 ;;
esac

TESSUP_HOME="$HOME_DIR" TESSUP_DIST_SERVER="file://$DIST" "$HOME_DIR/bin/tessup" install v0.2.0
list_out="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tessup" list)"
echo "$list_out" | grep -q "0.1.0"
echo "$list_out" | grep -q "0.2.0"

TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tessup" default 0.2.0
ver2="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" version)"
case "$ver2" in
    *"tess 0.2.0"*) ;;
    *) echo "FAIL: expected tess 0.2.0 after default switch, got: $ver2" >&2; exit 1 ;;
esac

# +override selector
ver1_ov="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" +0.1.0 version)"
case "$ver1_ov" in
    *"tess 0.1.0"*) ;;
    *) echo "FAIL: expected +0.1.0 override, got: $ver1_ov" >&2; exit 1 ;;
esac

# 4. Path-traversal +override must be rejected
echo "[e2e] reject +../bad traversal override"
if TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" +../bad version >/dev/null 2>&1; then
    echo "FAIL: +../bad override should have failed" >&2
    exit 1
fi

# 5. Repeated `tessup link` must NOT delete target directory contents
echo "[e2e] repeated tessup link symlink safety"
DEV_DIR="$TMP/local_dev"
mkdir -p "$DEV_DIR/bin" "$DEV_DIR/std"
printf '#!/bin/sh\necho "tess dev-linked"\n' > "$DEV_DIR/bin/tess"
chmod +x "$DEV_DIR/bin/tess"
printf ';; fake stdlib\n' > "$DEV_DIR/std/io.tess"
printf 'precious\n' > "$DEV_DIR/std/keep.txt"

TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tessup" link dev "$DEV_DIR"
TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tessup" link dev "$DEV_DIR"
if [ ! -f "$DEV_DIR/std/keep.txt" ]; then
    echo "FAIL: repeated tessup link deleted linked directory contents!" >&2
    exit 1
fi
dev_out="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" +dev version)"
case "$dev_out" in
    *"tess dev-linked"*) ;;
    *) echo "FAIL: expected dev-linked output, got: $dev_out" >&2; exit 1 ;;
esac

# Uninstall linked toolchain must remove only the symlink, preserving target dir
TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tessup" uninstall dev
if [ ! -f "$DEV_DIR/std/keep.txt" ]; then
    echo "FAIL: tessup uninstall dev deleted linked target contents!" >&2
    exit 1
fi

# 5b. Linking a live Tess source checkout (`tess-out/bin/tess` + sibling `../base/`, with `tess-min` fallback)
echo "[e2e] tessup link source checkout layout"
CHECKOUT_ROOT="$TMP/workspace_checkout"
CHECKOUT_DIR="$CHECKOUT_ROOT/tess"
mkdir -p "$CHECKOUT_DIR/tess-out/bin" "$CHECKOUT_ROOT/base"
printf ';; fake base library\n' > "$CHECKOUT_ROOT/base/io.tess"
printf '#!/bin/sh\necho "tess checkout-min"\n' > "$CHECKOUT_DIR/tess-out/bin/tess-min"
chmod +x "$CHECKOUT_DIR/tess-out/bin/tess-min"

TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tessup" link dev "$CHECKOUT_DIR"
min_out="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" +dev version)"
case "$min_out" in
    *"tess checkout-min"*) ;;
    *) echo "FAIL: expected checkout-min fallback output, got: $min_out" >&2; exit 1 ;;
esac

printf '#!/bin/sh\necho "tess checkout-full"\n' > "$CHECKOUT_DIR/tess-out/bin/tess"
chmod +x "$CHECKOUT_DIR/tess-out/bin/tess"
full_out="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" +dev version)"
case "$full_out" in
    *"tess checkout-full"*) ;;
    *) echo "FAIL: expected checkout-full output, got: $full_out" >&2; exit 1 ;;
esac
TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tessup" uninstall dev

# 6. SHA-256 mismatch rejection
echo "[e2e] SHA-256 mismatch rejection"
mkdir -p "$DIST/v0.9.9"
cp "$DIST/v0.1.0/tess-v0.1.0-${TRIPLE}.tar.gz" "$DIST/v0.9.9/tess-v0.9.9-${TRIPLE}.tar.gz"
printf '0000000000000000000000000000000000000000000000000000000000000000  bad.tar.gz\n' \
    > "$DIST/v0.9.9/tess-v0.9.9-${TRIPLE}.tar.gz.sha256"
if TESSUP_HOME="$HOME_DIR" TESSUP_DIST_SERVER="file://$DIST" "$HOME_DIR/bin/tessup" install v0.9.9 >/dev/null 2>&1; then
    echo "FAIL: corrupted SHA-256 archive should have been rejected" >&2
    exit 1
fi

# 7. Rolling `edge` channel install + in-place update
echo "[e2e] rolling edge install & update"
mkdir -p "$DIST/edge"
make_fake_release "edge"
TESSUP_HOME="$HOME_DIR" TESSUP_DIST_SERVER="file://$DIST" "$HOME_DIR/bin/tessup" install edge
edge_v1="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" +edge version)"
case "$edge_v1" in
    *"tess edge"*) ;;
    *) echo "FAIL: expected tess edge, got: $edge_v1" >&2; exit 1 ;;
esac

# Republish updated `edge` archive in place and verify `tessup update edge` replaces it
stage_edge2="$TMP/stage_edge_v2"
mkdir -p "$stage_edge2/bin" "$stage_edge2/base"
cat > "$stage_edge2/bin/tess" <<'EOF'
#!/bin/sh
echo "tess edge-rev2"
EOF
chmod +x "$stage_edge2/bin/tess"
printf ';; fake base library rev2\n' > "$stage_edge2/base/io.tess"
edge_arc="$DIST/edge/tess-edge-${TRIPLE}.tar.gz"
tar -C "$stage_edge2" -czf "$edge_arc" bin base
printf '%s  tess-edge-%s.tar.gz\n' "$(sha256_file "$edge_arc")" "$TRIPLE" > "${edge_arc}.sha256"

TESSUP_HOME="$HOME_DIR" TESSUP_DIST_SERVER="file://$DIST" "$HOME_DIR/bin/tessup" update edge
edge_v2="$(TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tess" +edge version)"
case "$edge_v2" in
    *"tess edge-rev2"*) ;;
    *) echo "FAIL: expected tess edge-rev2 after update, got: $edge_v2" >&2; exit 1 ;;
esac

# 8. self-update from local dist server
echo "[e2e] self-update"
printf '{"tag_name":"v0.2.0"}\n' > "$DIST/latest.json"
TESSUP_HOME="$HOME_DIR" TESSUP_DIST_SERVER="file://$DIST" "$HOME_DIR/bin/tessup" self-update
TESSUP_HOME="$HOME_DIR" "$HOME_DIR/bin/tessup" --version >/dev/null

echo "PASS: tessup local e2e suite succeeded"
