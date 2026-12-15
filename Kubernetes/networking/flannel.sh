#!/usr/bin/env bash
set -Eeuo pipefail

# Install the official Flannel CNI on an initialized Kubernetes cluster.

POD_CIDR="${POD_CIDR:-10.244.0.0/16}"
FLANNEL_MANIFEST_URL="https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml"
MANIFEST_FILE="$(mktemp)"
trap 'rm -f "$MANIFEST_FILE"' EXIT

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

configure_kubeconfig() {
    local invoking_user="${SUDO_USER:-}"

    if [[ -n "$invoking_user" && "$invoking_user" != "root" ]]; then
        local user_home
        user_home="$(getent passwd "$invoking_user" | cut -d: -f6)"
        export KUBECONFIG="$user_home/.kube/config"
    elif [[ -f /etc/kubernetes/admin.conf ]]; then
        export KUBECONFIG=/etc/kubernetes/admin.conf
    fi

    [[ -f "${KUBECONFIG:-}" ]] ||
        fail "Kubernetes kubeconfig not found. Configure kubectl after kubeadm init."

    kubectl cluster-info >/dev/null ||
        fail "Cannot connect to the Kubernetes API server."

    log_info "Kubernetes API connection verified."
}

validate_pod_cidr() {
    local node_cidr

    node_cidr="$(kubectl get nodes -o jsonpath='{.items[0].spec.podCIDR}')"

    [[ -n "$node_cidr" ]] ||
        fail "The Kubernetes node does not have an assigned Pod CIDR."

    [[ "$node_cidr" == "$POD_CIDR" ]] ||
        fail "Pod CIDR mismatch. Cluster: $node_cidr, Flannel: $POD_CIDR"

    log_info "Pod CIDR verified: $POD_CIDR"
}

download_flannel_manifest() {
    log_info "Downloading the official Flannel release manifest..."

    curl --fail --silent --show-error --location \
        "$FLANNEL_MANIFEST_URL" \
        --output "$MANIFEST_FILE"

    [[ -s "$MANIFEST_FILE" ]] ||
        fail "Flannel manifest download failed."

    grep -Fq '"Network": "'"$POD_CIDR"'"' "$MANIFEST_FILE" ||
        fail "Flannel manifest network does not match $POD_CIDR."

    log_info "Flannel manifest downloaded and Pod CIDR verified."
}

install_flannel() {
    log_info "Applying Flannel CNI..."

    kubectl apply -f "$MANIFEST_FILE"

    log_info "Waiting for Flannel DaemonSet rollout..."

    kubectl rollout status daemonset/kube-flannel-ds \
        --namespace kube-flannel \
        --timeout=300s
}

verify_flannel() {
    log_info "Checking Flannel pods..."

    kubectl get pods -n kube-flannel -o wide

    log_info "Checking Kubernetes nodes..."

    kubectl get nodes -o wide

    log_info "Flannel installation completed successfully."
}

main() {
    require_root
    command -v kubectl >/dev/null 2>&1 ||
        fail "kubectl is not installed."

    command -v curl >/dev/null 2>&1 ||
        fail "curl is not installed."

    configure_kubeconfig
    validate_pod_cidr
    download_flannel_manifest
    install_flannel
    verify_flannel
}

main "$@"
