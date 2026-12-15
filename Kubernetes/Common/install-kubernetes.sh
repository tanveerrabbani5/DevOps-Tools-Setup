#!/usr/bin/env bash
set -Eeuo pipefail

# Shared Kubernetes package installation for all nodes.
# Set K8S_PACKAGE_VERSION (for example v1.37.4) to pin a node to an
# existing control-plane version. Without it, the validated docs channel
# supplies the current stable minor channel.

COMMON_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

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

load_documentation_validator() {
    # shellcheck source=/dev/null
    source "$COMMON_DIR/documentation-validator.sh"

    validate_documentation ||
        fail "Kubernetes documentation validation failed."

    [[ -n "${K8S_MINOR_VERSION:-}" ]] ||
        fail "Kubernetes minor version was not detected."

    if [[ -n "${K8S_PACKAGE_VERSION:-}" ]]; then
        [[ "$K8S_PACKAGE_VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
            fail "K8S_PACKAGE_VERSION must use the full semantic version format, e.g. v1.37.4."

        # A worker must use the control-plane's minor channel, even when the
        # latest documentation snapshot has moved to a newer minor release.
        K8S_MINOR_VERSION="${K8S_PACKAGE_VERSION%.*}"
        export K8S_MINOR_VERSION
        log_info "Exact Kubernetes version requested: $K8S_PACKAGE_VERSION"
    else
        log_info "Using latest stable minor channel from documentation: $K8S_MINOR_VERSION"
    fi
}

check_containerd() {
    command -v containerd >/dev/null 2>&1 ||
        fail "Containerd is not installed. Run configure-containerd.sh first."

    systemctl is-active --quiet containerd ||
        fail "Containerd service is not running."

    [[ -S /run/containerd/containerd.sock ]] ||
        fail "Containerd CRI socket is unavailable."
}

configure_kubernetes_repository() {
    local keyring="/etc/apt/keyrings/kubernetes-apt-keyring.gpg"
    local repository="https://pkgs.k8s.io/core:/stable:/${K8S_MINOR_VERSION}/deb/"

    log_info "Configuring official Kubernetes APT repository: $repository"

    install -d -m 0755 /etc/apt/keyrings

    curl -fsSL "${repository}Release.key" |
        gpg --dearmor --yes -o "$keyring"

    chmod 0644 "$keyring"

    cat > /etc/apt/sources.list.d/kubernetes.list <<EOF
deb [signed-by=${keyring}] ${repository} /
EOF

    chmod 0644 /etc/apt/sources.list.d/kubernetes.list

    apt-get update
}

select_package_version() {
    local package="$1"
    local selected

    if [[ -n "${K8S_PACKAGE_VERSION:-}" ]]; then
        local requested_package_version="${K8S_PACKAGE_VERSION#v}"

        selected="$(
            apt-cache madison "$package" |
                awk -v prefix="$requested_package_version" '
                    index($3, prefix "-") == 1 || $3 == prefix { print $3; exit }
                '
        )"

        [[ -n "$selected" ]] ||
            fail "Exact package version $K8S_PACKAGE_VERSION is unavailable for $package in stable channel $K8S_MINOR_VERSION. Refusing to install a different patch version."
    else
        selected="$(apt-cache policy "$package" | awk '/Candidate:/ {print $2}')"
        [[ -n "$selected" && "$selected" != "(none)" ]] ||
            fail "No APT candidate found for $package."
    fi

    printf '%s' "$selected"
}

install_matching_packages() {
    local kubeadm_version kubelet_version kubectl_version

    kubeadm_version="$(select_package_version kubeadm)"
    kubelet_version="$(select_package_version kubelet)"
    kubectl_version="$(select_package_version kubectl)"

    [[ "$kubeadm_version" == "$kubelet_version" &&
       "$kubeadm_version" == "$kubectl_version" ]] ||
        fail "Kubernetes package versions do not match. kubeadm=$kubeadm_version kubelet=$kubelet_version kubectl=$kubectl_version"

    [[ "$kubeadm_version" == "${K8S_MINOR_VERSION#v}".* ]] ||
        fail "APT package version $kubeadm_version does not match channel $K8S_MINOR_VERSION."

    if [[ -n "${K8S_PACKAGE_VERSION:-}" &&
          ! "$kubeadm_version" =~ ^${K8S_PACKAGE_VERSION#v}(-|$) ]]; then
        fail "APT package $kubeadm_version does not match requested Kubernetes version $K8S_PACKAGE_VERSION."
    fi

    log_info "Installing matching Kubernetes packages: $kubeadm_version"

    # Release previous holds before an intentional package installation.
    apt-mark unhold kubeadm kubelet kubectl >/dev/null 2>&1 || true

    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        "kubeadm=$kubeadm_version" \
        "kubelet=$kubelet_version" \
        "kubectl=$kubectl_version"

    apt-mark hold kubeadm kubelet kubectl
}

enable_kubelet() {
    log_info "Enabling kubelet..."
    systemctl enable kubelet

    # Kubelet may restart until kubeadm initializes or joins this node.
    log_info "Kubelet enabled. Restarts before cluster initialization/join are expected."
}

verify_installation() {
    local kubeadm_version kubelet_version kubectl_version

    kubeadm_version="$(kubeadm version -o short)"
    kubelet_version="$(kubelet --version | awk '{print $2}')"
    kubectl_version="$(
        kubectl version --client -o json |
            python3 -c 'import json,sys; print(json.load(sys.stdin)["clientVersion"]["gitVersion"])'
    )"

    log_info "kubeadm: $kubeadm_version"
    log_info "kubelet: $kubelet_version"
    log_info "kubectl: $kubectl_version"

    for version in "$kubeadm_version" "$kubelet_version" "$kubectl_version"; do
        [[ "$version" == "$K8S_MINOR_VERSION".* ]] ||
            fail "Installed version $version does not match $K8S_MINOR_VERSION."

        if [[ -n "${K8S_PACKAGE_VERSION:-}" &&
              "$version" != "$K8S_PACKAGE_VERSION" ]]; then
            fail "Installed version $version does not exactly match requested $K8S_PACKAGE_VERSION."
        fi
    done

    log_info "Kubernetes package installation completed successfully."
}

main() {
    require_root
    load_documentation_validator
    check_containerd
    configure_kubernetes_repository
    install_matching_packages
    enable_kubelet
    verify_installation
}

main "$@"
