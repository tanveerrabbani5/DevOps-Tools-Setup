#!/usr/bin/env bash
set -Eeuo pipefail

# Complete Kubernetes worker-node installation.
# Intended for a fresh Ubuntu EC2 instance.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
KUBERNETES_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

CRI_SOCKET="unix:///run/containerd/containerd.sock"

log_info() {
    printf '\n[INFO] %s\n' "$1"
}

log_error() {
    printf '\n[ERROR] %s\n' "$1" >&2
}

fail() {
    log_error "$1"
    exit 1
}

require_root() {
    [[ "$EUID" -eq 0 ]] || fail "Run using sudo."
}

check_fresh_node() {
    if [[ -f /etc/kubernetes/kubelet.conf ]] ||
       [[ -f /etc/kubernetes/admin.conf ]] ||
       [[ -f /etc/kubernetes/manifests/kube-apiserver.yaml ]]; then
        fail "Existing Kubernetes configuration detected. Use a fresh worker node or investigate before continuing."
    fi

    if [[ -d /etc/cni/net.d ]] &&
       find /etc/cni/net.d -maxdepth 1 -type f -print -quit | grep -q .; then
        fail "Existing CNI configuration detected. Investigate before continuing."
    fi
}

run_shared_installers() {
    log_info "Step 1/3: Preparing the operating system..."
    bash "$KUBERNETES_DIR/Common/prerequisites.sh"

    log_info "Step 2/3: Configuring containerd..."
    bash "$KUBERNETES_DIR/Common/configure-containerd.sh"

    log_info "Step 3/3: Installing Kubernetes packages..."
    bash "$KUBERNETES_DIR/Common/install-kubernetes.sh"
}

collect_join_details() {
    local endpoint
    local token
    local discovery_hash
    local port

    printf '\n'
    printf '%s\n' "Enter the connection details from the control-plane join command."
    printf '%s\n' "Do not paste the entire command. Enter each value separately."
    printf '\n'

    read -r -p "Control-plane endpoint (IP-or-DNS:6443): " endpoint
    read -r -p "Bootstrap token: " token
    read -r -p "Discovery CA hash (sha256:...): " discovery_hash

    [[ "$endpoint" =~ ^[A-Za-z0-9.-]+:[0-9]{1,5}$ ]] ||
        fail "Invalid control-plane endpoint format."

    port="${endpoint##*:}"
    (( 10#$port >= 1 && 10#$port <= 65535 )) ||
        fail "Invalid endpoint port."

    [[ "$token" =~ ^[a-z0-9]{6}\.[a-z0-9]{16}$ ]] ||
        fail "Invalid bootstrap token format."

    [[ "$discovery_hash" =~ ^sha256:[a-fA-F0-9]{64}$ ]] ||
        fail "Invalid discovery CA hash format."

    CONTROL_PLANE_ENDPOINT="$endpoint"
    BOOTSTRAP_TOKEN="$token"
    DISCOVERY_HASH="$discovery_hash"
}

verify_kubernetes_version() {
    local installed_version
    local control_plane_minor

    installed_version="$(kubeadm version -o short)"
    control_plane_minor="${CONTROL_PLANE_VERSION%.*}"

    [[ "$CONTROL_PLANE_VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
        fail "Invalid control-plane version format."

    [[ "${installed_version%.*}" == "$control_plane_minor" ]] ||
        fail "Worker kubeadm version $installed_version does not match control-plane minor version $control_plane_minor. Install matching Kubernetes packages before joining."

    log_info "Worker kubeadm version: $installed_version"
    log_info "Control-plane version: $CONTROL_PLANE_VERSION"
    log_info "Kubernetes minor versions match."
}

join_cluster() {
    log_info "Joining the Kubernetes cluster..."

    kubeadm join "$CONTROL_PLANE_ENDPOINT" \
        --token "$BOOTSTRAP_TOKEN" \
        --discovery-token-ca-cert-hash "$DISCOVERY_HASH" \
        --cri-socket "$CRI_SOCKET"

    unset BOOTSTRAP_TOKEN DISCOVERY_HASH
}

verify_worker() {
    log_info "Verifying worker kubelet service..."

    systemctl is-enabled --quiet kubelet ||
        fail "Kubelet is not enabled."

    systemctl is-active --quiet kubelet ||
        fail "Kubelet service is not active."

    [[ -f /etc/kubernetes/kubelet.conf ]] ||
        fail "Worker kubeconfig was not created."

    log_info "Worker successfully joined the cluster."
    log_info "Run 'kubectl get nodes -o wide' on the control-plane to verify this worker."
}

main() {
    require_root
    check_fresh_node
    run_shared_installers

    printf '\n'
    read -r -p "Enter the control-plane Kubernetes version (example: v1.37.4): " CONTROL_PLANE_VERSION

    verify_kubernetes_version
    collect_join_details
    join_cluster
    verify_worker
}

main "$@"
