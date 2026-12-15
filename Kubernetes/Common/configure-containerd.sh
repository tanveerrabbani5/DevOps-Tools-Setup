#!/usr/bin/env bash
set -Eeuo pipefail

# Shared containerd installation and configuration.
# Supports containerd 1.x (TOML v2) and 2.x (TOML v3).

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
    local version major config_version plugin_prefix backup_file

    version="$(containerd --version | awk '{print $3}')"
    major="${version%%.*}"

    [[ "$major" =~ ^[0-9]+$ ]] ||
        fail "Unable to detect containerd major version: $version"

    case "$major" in
        1)
            config_version=2
            plugin_prefix='plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options'
            ;;
        2)
            config_version=3
            plugin_prefix="plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runc.options"
            ;;
        *)
            fail "Unsupported containerd major version: $major"
            ;;
    esac

    log_info "Detected containerd version: $version"

    install -d -m 0755 /etc/containerd

    if [[ -f "$CONTAINERD_CONFIG" ]]; then
        backup_file="${CONTAINERD_CONFIG}.backup.$(date +%Y%m%d%H%M%S)"
        cp -a "$CONTAINERD_CONFIG" "$backup_file"
        log_info "Existing configuration backed up to $backup_file"
    fi

    log_info "Generating a fresh default containerd configuration..."
    containerd config default > "$CONTAINERD_CONFIG"

    log_info "Setting SystemdCgroup in the existing runtime options table..."

    # Edit the existing TOML key inside the exact runtime table. Do not append
    # a duplicate TOML table. tomllib then validates syntax and uniqueness.
    python3 - "$CONTAINERD_CONFIG" "$config_version" "$plugin_prefix" <<'PY'
import re
import sys
import tomllib
from pathlib import Path

config_path = Path(sys.argv[1])
expected_version = int(sys.argv[2])
section_name = sys.argv[3]
text = config_path.read_text()

# Header matching allows either quoted or unquoted plugin table keys while
# requiring the exact semantic table path for the selected containerd major.
header_re = re.compile(r"(?m)^\s*\[(?P<header>[^\[\]\n]+)\]\s*(?:#.*)?$")
matches = []

def normalize_header(value: str) -> str:
    # Extract bare/double-quoted/single-quoted TOML key components.
    parts = []
    token_re = re.compile(r"""\s*(?:\.\s*)?(?:"([^"]+)"|'([^']+)'|([A-Za-z0-9_-]+))""")
    pos = 0
    while pos < len(value):
        match = token_re.match(value, pos)
        if not match:
            raise ValueError(f"Unsupported TOML table header syntax: [{value}]")
        parts.append(next(group for group in match.groups() if group is not None))
        pos = match.end()
    return tuple(parts)

expected_parts = normalize_header(section_name)

for match in header_re.finditer(text):
    try:
        actual_parts = normalize_header(match.group("header"))
    except ValueError:
        continue
    if actual_parts == expected_parts:
        matches.append(match)

if len(matches) != 1:
    raise SystemExit(
        f"Expected exactly one runtime options table {section_name!r}; "
        f"found {len(matches)}. Refusing to create or append a duplicate table."
    )

table = matches[0]
next_table = header_re.search(text, table.end())
table_end = next_table.start() if next_table else len(text)
body = text[table.end():table_end]

key_re = re.compile(r"(?m)^(?P<indent>[ \t]*)SystemdCgroup[ \t]*=[^\n]*(?:\n|$)")
key_matches = list(key_re.finditer(body))

if len(key_matches) > 1:
    raise SystemExit("Duplicate SystemdCgroup keys found in runtime options table.")

if key_matches:
    key_match = key_matches[0]
    replacement = f"{key_match.group('indent')}SystemdCgroup = true\n"
    body = body[:key_match.start()] + replacement + body[key_match.end():]
else:
    body = body.rstrip("\n") + "\n  SystemdCgroup = true\n"

text = text[:table.end()] + body + text[table_end:]

# Ensure containerd's expected config schema version is explicitly correct.
version_re = re.compile(r"(?m)^version\s*=\s*\d+\s*(?:#.*)?$")
versions = list(version_re.finditer(text))
if len(versions) != 1:
    raise SystemExit(f"Expected exactly one top-level version setting; found {len(versions)}.")
vm = versions[0]
text = text[:vm.start()] + f"version = {expected_version}" + text[vm.end():]

# Parse the complete TOML document. This rejects duplicate tables/keys and
# malformed syntax before containerd is restarted.
parsed = tomllib.loads(text)

if parsed.get("version") != expected_version:
    raise SystemExit("Generated containerd TOML version does not match expected version.")

# Verify the requested option exists at the expected semantic table path.
cursor = parsed
for component in expected_parts:
    if component not in cursor:
        raise SystemExit(f"Missing expected TOML table component: {component}")
    cursor = cursor[component]

if cursor.get("SystemdCgroup") is not True:
    raise SystemExit("SystemdCgroup is not true in the expected runtime options table.")

config_path.write_text(text)
PY

    # Independent validation with the containerd binary as an additional check.
    containerd --config "$CONTAINERD_CONFIG" config dump >/dev/null ||
        fail "containerd rejected the generated configuration."

    log_info "Containerd configuration syntax and runtime settings validated."

    # The CRI plugin must not be disabled.
    if grep -Eq '^[[:space:]]*disabled_plugins[[:space:]]*=.*cri' "$CONTAINERD_CONFIG"; then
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
    systemctl --no-pager --full status containerd | head -n 8 || true
}

main() {
    require_root
    install_containerd
    configure_containerd
    start_containerd
    verify_containerd
}

main "$@"
