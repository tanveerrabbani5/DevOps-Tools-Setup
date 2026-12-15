#!/usr/bin/env bash
set -Eeuo pipefail

# Shared Kubernetes package installation for all nodes.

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

    log_info "Target Kubernetes version channel: $K8S_MINOR_VERSION"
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

    log_info "Configuring official Kubernetes APT repository..."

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

install_matching_packages() {
    local kubeadm_version
    local kubelet_version
    local kubectl_version

    kubeadm_version="$(apt-cache policy kubeadm | awk '/Candidate:/ {print $2}')"
    kubelet_version="$(apt-cache policy kubelet | awk '/Candidate:/ {print $2}')"
    kubectl_version="$(apt-cache policy kubectl | awk '/Candidate:/ {print $2}')"

    for package_version in "$kubeadm_version" "$kubelet_version" "$kubectl_version"; do
        [[ -n "$package_version" && "$package_version" != "(none)" ]] ||
            fail "Could not find a candidate version for all Kubernetes packages."
    done

    [[ "$kubeadm_version" == "$kubelet_version" &&
       "$kubeadm_version" == "$kubectl_version" ]] ||
        fail "Kubernetes package versions do not match. kubeadm=$kubeadm_version kubelet=$kubelet_version kubectl=$kubectl_version"

    [[ "$kubeadm_version" == "${K8S_MINOR_VERSION#v}".* ]] ||
        fail "APT candidate $kubeadm_version does not match $K8S_MINOR_VERSION."

    log_info "Installing matching Kubernetes packages: $kubeadm_version"

    # Release any previous package holds before an intentional reinstall.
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

    # Kubelet may restart until kubeadm initializes or joins the node.
    log_info "Kubelet enabled. Restarting before cluster initialization is expected."
}

verify_installation() {
    local kubeadm_version
    local kubelet_version
    local kubectl_version

    kubeadm_version="$(kubeadm version -o short)"
    kubelet_version="$(kubelet --version | awk '{print $2}')"
    kubectl_version="$(kubectl version --client -o json | python3 -c 'import json,sys; print(json.load(sys.stdin)["clientVersion"]["gitVersion"])')"

    log_info "kubeadm: $kubeadm_version"
    log_info "kubelet: $kubelet_version"
    log_info "kubectl: $kubectl_version"

    for version in "$kubeadm_version" "$kubelet_version" "$kubectl_version"; do
        [[ "$version" == "$K8S_MINOR_VERSION".* ]] ||
            fail "Installed version $version does not match $K8S_MINOR_VERSION."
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
