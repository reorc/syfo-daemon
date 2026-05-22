#!/usr/bin/env sh
# syfo one-click installer.
#
# Usage:
#   curl -fsSL https://github.com/reorc/syfo-daemon/releases/latest/download/install.sh \
#       | sh -s -- --server-url <URL> --api-key <sk_machine_*>
#
# Detects this host's OS/arch, downloads the matching syfo binary from the
# GitHub release, sha256-verifies it against checksums.txt, places it on PATH,
# then hands off to `syfo daemon install` (which writes config and installs +
# starts the systemd service, with a permission downgrade when not root).
#
# The apiKey is issued by the web "Add Computer" flow and passed straight in
# on the CLI; the daemon connects to the server using the values you provide.
#
# Env overrides:
#   SYFO_INSTALL_DIR    target dir for the binary (default /usr/local/bin)
#   SYFO_RELEASE_BASE   release asset base URL (default the latest GitHub release)
set -eu

SERVER_URL=""
API_KEY=""
INSTALL_DIR="${SYFO_INSTALL_DIR:-/usr/local/bin}"
RELEASE_BASE="${SYFO_RELEASE_BASE:-https://github.com/reorc/syfo-daemon/releases/latest/download}"

while [ $# -gt 0 ]; do
	case "$1" in
		--server-url) SERVER_URL="${2:-}"; shift 2 ;;
		--server-url=*) SERVER_URL="${1#*=}"; shift ;;
		--api-key) API_KEY="${2:-}"; shift 2 ;;
		--api-key=*) API_KEY="${1#*=}"; shift ;;
		*) echo "syfo install: unknown argument: $1" >&2; exit 2 ;;
	esac
done

if [ -z "$SERVER_URL" ]; then
	echo "syfo install: --server-url <URL> is required" >&2
	exit 2
fi
if [ -z "$API_KEY" ]; then
	echo "syfo install: --api-key <sk_machine_*> is required" >&2
	exit 2
fi

# --- resolve the release asset for this host -------------------------------

os="$(uname -s)"
case "$os" in
	Linux)  OS=linux ;;
	Darwin) OS=darwin ;;
	*) echo "syfo install: unsupported OS '$os' (need Linux or Darwin)" >&2; exit 1 ;;
esac

arch="$(uname -m)"
case "$arch" in
	x86_64 | amd64)  ARCH=amd64 ;;
	aarch64 | arm64) ARCH=arm64 ;;
	*) echo "syfo install: unsupported arch '$arch' (need x86_64 or arm64)" >&2; exit 1 ;;
esac

ASSET="syfo-${OS}-${ARCH}"

# --- pick a downloader -----------------------------------------------------

if command -v curl >/dev/null 2>&1; then
	fetch() { curl -fsSL "$1" -o "$2"; }
elif command -v wget >/dev/null 2>&1; then
	fetch() { wget -q -O "$2" "$1"; }
else
	echo "syfo install: need curl or wget on PATH" >&2
	exit 1
fi

# --- download + checksum-verify --------------------------------------------

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "syfo install: downloading ${ASSET} ..." >&2
if ! fetch "${RELEASE_BASE}/${ASSET}" "$TMP/syfo"; then
	echo "syfo install: failed to download ${RELEASE_BASE}/${ASSET}" >&2
	exit 1
fi
if ! fetch "${RELEASE_BASE}/checksums.txt" "$TMP/checksums.txt"; then
	echo "syfo install: failed to download ${RELEASE_BASE}/checksums.txt" >&2
	exit 1
fi

expected="$(awk -v f="$ASSET" '$2 == f { print $1 }' "$TMP/checksums.txt")"
if [ -z "$expected" ]; then
	echo "syfo install: no checksum entry for ${ASSET} in checksums.txt" >&2
	exit 1
fi
if command -v sha256sum >/dev/null 2>&1; then
	actual="$(sha256sum "$TMP/syfo" | awk '{ print $1 }')"
elif command -v shasum >/dev/null 2>&1; then
	actual="$(shasum -a 256 "$TMP/syfo" | awk '{ print $1 }')"
else
	echo "syfo install: need sha256sum or shasum to verify the download" >&2
	exit 1
fi
if [ "$expected" != "$actual" ]; then
	echo "syfo install: checksum mismatch for ${ASSET}" >&2
	echo "  expected $expected" >&2
	echo "  actual   $actual" >&2
	exit 1
fi

# --- place the binary on PATH ----------------------------------------------

if ! mkdir -p "$INSTALL_DIR" 2>/dev/null || [ ! -w "$INSTALL_DIR" ]; then
	echo "syfo install: $INSTALL_DIR is not writable." >&2
	echo "  Re-run with sudo, or point SYFO_INSTALL_DIR at a writable" >&2
	echo "  directory already on PATH, e.g.:" >&2
	echo "    ... | SYFO_INSTALL_DIR=\"\$HOME/.local/bin\" sh -s -- --server-url ... --api-key ..." >&2
	exit 1
fi
mv "$TMP/syfo" "$INSTALL_DIR/syfo"
chmod 0755 "$INSTALL_DIR/syfo"
if ! "$INSTALL_DIR/syfo" version >/dev/null 2>&1; then
	echo "syfo install: the downloaded binary failed to run on this host" >&2
	exit 1
fi
echo "syfo install: installed $INSTALL_DIR/syfo" >&2

# --- hand off to the daemon installer --------------------------------------

exec "$INSTALL_DIR/syfo" daemon install --server-url "$SERVER_URL" --api-key "$API_KEY"
