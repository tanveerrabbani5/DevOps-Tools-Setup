#!/usr/bin/env bash
set -Eeuo pipefail

# Shared containerd installation and configuration.

CONTAINERD_CONFIG="/etc/containerd/config.toml"
CONTAINERD_SOCKET="unix:///run/containerd/containerd.sock"

log_info() {
    printf '[INFO] %s\n' "$1"
}

log_error() {
    printf '[ERROR] %s\n' "$1" >&2
}

fail() {
    log_error "$1"
    exit 1
}

require_root() {
    [[ "$EUID" -eq 0 ]] || fail "Run this script with sudo."
}

install_containerd() {
    if ! command -v containerd >/dev/null 2>&1; then
        log_info "Installing containerd..."
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get install -y containerd
    else
        log_info "Containerd is already installed."
    fi

    command -v containerd >/dev/null 2>&1 ||
        fail "Containerd installation failed."
}

configure_containerd() {
    local version
    local major
    local config_version
    local plugin_section

    version="$(containerd --version | awk '{print $3}')"
    major="${version%%.*}"

    [[ "$major" =~ ^[0-9]+$ ]] ||
        fail "Unable to detect containerd major version: $version"

    case "$major" in
        1)
            config_version=2
            plugin_section='[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options]'
            ;;
        2)
            config_version=3
            plugin_section="[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runc.options]"
            ;;
        *)
            fail "Unsupported containerd major version: $major"
            ;;
    esac

    log_info "Detected containerd version: $version"

    mkdir -p /etc/containerd

    if [[ -f "$CONTAINERD_CONFIG" ]]; then
        cp -a "$CONTAINERD_CONFIG" \
            "${CONTAINERD_CONFIG}.backup.$(date +%Y%m%d%H%M%S)"
    fi

    log_info "Generating default containerd configuration..."
    containerd config default > "$CONTAINERD_CONFIG"

    log_info "Configuring systemd cgroup driver..."

    python3 - "$CONTAINERD_CONFIG" "$config_version" "$plugin_section" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
config_version = sys.argv[2]
section = sys.argv[3]

content = path.read_text()

# Remove any existing SystemdCgroup setting to avoid duplicates.
content = re.sub(
    r"(?m)^[ \t]*SystemdCgroup[ \t]*=[ \t]*(?:true|false)[ \t]*\n?",
    "",
    content,
)

# Ensure the expected config version is present.
content = re.sub(
    r"(?m)^version[ \t]*=[ \t]*\d+[ \t]*$",
    f"version = {config_version}",
    content,
    count=1,
)

if not re.search(r"(?m)^version[ \t]*=", content):
    content = f"version = {config_version}\n\n" + content

# Locate the exact runtime options section.
pattern = re.escape(section)
match = re.search(r"(?m)^" + pattern + r"[ \t]*$", content)

if not match:
    content = content.rstrip() + "\n\n" + section + "\n  SystemdCgroup = true\n"
else:
    insert_at = match.end()
    content = (
        content[:insert_at]
        + "\n  SystemdCgroup = true"
        + content[insert_at:]
    )

path.write_text(content)
PY

    grep -Fq "$plugin_section" "$CONTAINERD_CONFIG" ||
        fail "Expected containerd runtime configuration section not found."

    grep -A 2 -F "$plugin_section" "$CONTAINERD_CONFIG" |
        grep -q 'SystemdCgroup = true' ||
        fail "SystemdCgroup setting was not applied."

    if grep -Eq 'disabled_plugins.*cri' "$CONTAINERD_CONFIG"; then
        fail "CRI appears in containerd disabled_plugins. Review the configuration."
    fi
}

start_containerd() {
    log_info "Enabling and restarting containerd..."

    systemctl enable containerd
    systemctl restart containerd

    systemctl is-active --quiet containerd ||
        fail "Containerd service is not active."
}

verify_containerd() {
    log_info "Verifying containerd CRI socket..."

    [[ -S /run/containerd/containerd.sock ]] ||
        fail "Containerd CRI socket was not created."

    if command -v crictl >/dev/null 2>&1; then
        crictl \
            --runtime-endpoint="$CONTAINERD_SOCKET" \
            info >/dev/null ||
            fail "Containerd CRI verification failed."
    else
        log_info "crictl is not installed; CRI socket availability verified."
    fi

    log_info "Containerd configuration completed successfully."
    containerd --version
    systemctl --no-pager --full status containerd | head -n 8
}

main() {
    require_root
    install_containerd
    configure_containerd
    start_containerd
    verify_containerd
}

main "$@"
