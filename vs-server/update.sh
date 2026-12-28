#!/usr/bin/env bash
set -euo pipefail

# Install/update code-server for the invoking user. Run as that user (sudo is
# used only for apt/systemctl), not as root directly.

RELEASE_API="https://api.github.com/repos/coder/code-server/releases/latest"
TARGET_USER="${SUDO_USER:-$(id -un)}"

if [[ "$TARGET_USER" == "root" && -z "${SUDO_USER:-}" ]]; then
    echo "Run this script as the user that should run code-server (sudo is used for installation)." >&2
    exit 1
fi

if ! id "$TARGET_USER" >/dev/null 2>&1; then
    echo "User ${TARGET_USER} does not exist." >&2
    exit 1
fi

for command_name in curl apt-get systemctl; do
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "${command_name} is required but was not found in PATH." >&2
        exit 1
    fi
done

run_root() {
    if [[ ${EUID} -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

case "$(uname -m)" in
    x86_64 | amd64) ARCH="amd64" ;;
    aarch64 | arm64) ARCH="arm64" ;;
    armv7l) ARCH="armhf" ;;
    *)
        echo "Unsupported architecture: $(uname -m)" >&2
        exit 1
        ;;
esac

tmpdir="$(mktemp -d)"
cleanup() {
    rm -rf -- "$tmpdir"
}
trap cleanup EXIT

api_json="$(curl -fsSL \
    -H 'Accept: application/vnd.github+json' \
    -H 'User-Agent: proxmox-setup' \
    "$RELEASE_API")"

version="$(printf '%s\n' "$api_json" | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p' | head -n 1)"
if [[ -z "$version" ]]; then
    echo "Could not determine the latest code-server version." >&2
    exit 1
fi

deb="code-server_${version}_${ARCH}.deb"
url="https://github.com/coder/code-server/releases/download/v${version}/${deb}"

echo "Installing code-server v${version} (${ARCH}) for ${TARGET_USER}..."
curl -fL --retry 3 --retry-delay 2 --connect-timeout 15 -o "${tmpdir}/${deb}" "$url"

run_root apt-get install -y "${tmpdir}/${deb}"
run_root systemctl enable --now "code-server@${TARGET_USER}"
run_root systemctl restart "code-server@${TARGET_USER}"

echo "Installation finished: code-server v${version} for ${TARGET_USER}."
