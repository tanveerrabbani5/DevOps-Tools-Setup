#!/usr/bin/env bash
set -Eeuo pipefail

# Shared OS preparation for Kubernetes control-plane and worker nodes.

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

check_operating_system() {
    [[ -r /etc/os-release ]] || fail "Cannot identify the operating system."

    # shellcheck disable=SC1091
    source /etc/os-release

    [[ "${ID:-}" == "ubuntu" ]] || fail "Only Ubuntu is currently supported."

    command -v systemctl >/dev/null 2>&1 ||
        fail "systemd is required."

    command -v apt-get >/dev/null 2>&1 ||
        fail "APT package manager is required."

    log_info "Operating system: ${PRETTY_NAME:-Ubuntu}"
}

check_architecture() {
    local architecture
    architecture="$(dpkg --print-architecture)"

    case "$architecture" in
        amd64|arm64)
            log_info "Supported architecture: $architecture"
            ;;
        *)
            fail "Unsupported architecture: $architecture"
            ;;
    esac
}

check_resources() {
    local memory_mb
    local cpu_count

    memory_mb="$(awk '/MemTotal/ { printf "%d", $2 / 1024 }' /proc/meminfo)"
    cpu_count="$(nproc)"

    log_info "Available system memory: ${memory_mb} MB"
    log_info "Available CPU cores: $cpu_count"

    (( memory_mb >= 1900 )) ||
        fail "At least 2 GB of RAM is required. Detected: ${memory_mb} MB"

    (( cpu_count >= 2 )) ||
        fail "At least 2 CPU cores are required. Detected: $cpu_count"
}

install_base_packages() {
    log_info "Updating APT package indexes..."

    apt-get update

    log_info "Installing required base packages..."

    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        ca-certificates \
        curl \
        gpg \
        apt-transport-https \
        software-properties-common
}

configure_swap() {
    log_info "Disabling swap..."

    swapoff -a

    if [[ -f /etc/fstab ]]; then
        cp -a /etc/fstab "/etc/fstab.kubernetes-backup"

        sed -i -E \
            '/^[[:space:]]*#/! { /[[:space:]]swap[[:space:]]/ s/^/# Kubernetes disabled swap: /; }' \
            /etc/fstab
    fi

    if [[ -z "$(swapon --noheadings)" ]]; then
        log_info "Swap is disabled."
    else
        fail "Swap is still active."
    fi
}

configure_kernel_modules() {
    log_info "Configuring required kernel modules..."

    cat > /etc/modules-load.d/kubernetes.conf <<'EOF'
overlay
br_netfilter
EOF

    modprobe overlay
    modprobe br_netfilter

    lsmod | grep -q '^overlay ' ||
        fail "Failed to load overlay kernel module."

    lsmod | grep -q '^br_netfilter ' ||
        fail "Failed to load br_netfilter kernel module."

    log_info "Required kernel modules loaded."
}

configure_networking() {
    log_info "Applying Kubernetes networking settings..."

    cat > /etc/sysctl.d/99-kubernetes-cri.conf <<'EOF'
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
EOF

    sysctl --system >/dev/null

    [[ "$(sysctl -n net.ipv4.ip_forward)" == "1" ]] ||
        fail "IPv4 forwarding is not enabled."

    [[ "$(sysctl -n net.bridge.bridge-nf-call-iptables)" == "1" ]] ||
        fail "Bridge netfilter for iptables is not enabled."

    log_info "Kubernetes networking settings applied."
}

main() {
    require_root
    check_operating_system
    check_architecture
    check_resources
    install_base_packages
    configure_swap
    configure_kernel_modules
    configure_networking

    log_info "OS prerequisites completed successfully."
}

main "$@"
