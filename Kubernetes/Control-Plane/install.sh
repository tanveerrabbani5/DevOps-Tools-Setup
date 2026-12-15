#!/usr/bin/env bash
set -Eeuo pipefail

# Complete Kubernetes control-plane installation.
# Intended for a fresh Ubuntu EC2 instance.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
KUBERNETES_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

POD_CIDR="${POD_CIDR:-10.244.0.0/16}"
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
    if [[ -f /etc/kubernetes/admin.conf ]] ||
       [[ -f /etc/kubernetes/manifests/kube-apiserver.yaml ]]; then
        fail "This machine already appears to have an initialized control plane. Refusing to initialize again."
    fi

    if [[ -d /etc/cni/net.d ]] &&
       find /etc/cni/net.d -maxdepth 1 -type f -print -quit | grep -q .; then
        fail "Existing CNI configuration detected. Use a fresh node or investigate before continuing."
    fi
}

detect_private_ip() {
    local detected_ip

    detected_ip="$(
        ip -4 route get 1.1.1.1 |
        awk '{for (i=1; i<=NF; i++) if ($i=="src") {print $(i+1); exit}}'
    )"

    [[ -n "$detected_ip" ]] ||
        fail "Could not detect the private IPv4 address."

    python3 - "$detected_ip" <<'PY'
import ipaddress
import sys

address = ipaddress.ip_address(sys.argv[1])
if not address.is_private:
    raise SystemExit("Detected address is not a private IP address.")
PY

    PRIVATE_IP="${CONTROL_PLANE_IP:-$detected_ip}"

    python3 - "$PRIVATE_IP" <<'PY'
import ipaddress
import sys

try:
    address = ipaddress.ip_address(sys.argv[1])
except ValueError:
    raise SystemExit("CONTROL_PLANE_IP is not a valid IP address.")

if not address.is_private:
    raise SystemExit("CONTROL_PLANE_IP must be a private IP address.")
PY

    ip -4 addr show | grep -Fq "$PRIVATE_IP" ||
        fail "Control-plane IP $PRIVATE_IP is not assigned to this machine."

    log_info "Control-plane private IP: $PRIVATE_IP"
}

validate_pod_cidr() {
    python3 - "$POD_CIDR" <<'PY'
import ipaddress
import subprocess
import sys

try:
    pod_network = ipaddress.ip_network(sys.argv[1], strict=True)
except ValueError as exc:
    raise SystemExit(f"Invalid Pod CIDR: {exc}")

if not isinstance(pod_network, ipaddress.IPv4Network):
    raise SystemExit("Only IPv4 Pod CIDRs are supported by this installer.")

if pod_network.prefixlen != 16:
    raise SystemExit("This Flannel installer currently requires a /16 Pod CIDR.")

routes = subprocess.run(
    ["ip", "-4", "-o", "route", "show"],
    capture_output=True,
    text=True,
    check=True,
).stdout

for line in routes.splitlines():
    field = line.split()[0]
    try:
        route_network = ipaddress.ip_network(field, strict=False)
    except ValueError:
        continue

    if pod_network.overlaps(route_network):
        # Ignore the default route: it is not a directly connected subnet.
        if route_network.prefixlen == 0:
            continue
        raise SystemExit(
            f"Pod CIDR {pod_network} overlaps existing route {route_network}."
        )
PY

    log_info "Pod CIDR validated: $POD_CIDR"
}

run_shared_installers() {
    log_info "Step 1/5: Preparing the operating system..."
    bash "$KUBERNETES_DIR/Common/prerequisites.sh"

    log_info "Step 2/5: Configuring containerd..."
    bash "$KUBERNETES_DIR/Common/configure-containerd.sh"

    log_info "Step 3/5: Installing Kubernetes packages..."
    bash "$KUBERNETES_DIR/Common/install-kubernetes.sh"
}

initialize_control_plane() {
    local kubernetes_version

    kubernetes_version="$(kubeadm version -o short)"

    [[ "$kubernetes_version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
        fail "Could not detect the installed kubeadm version."

    log_info "Step 4/5: Pulling Kubernetes control-plane images..."
    kubeadm config images pull \
        --kubernetes-version "$kubernetes_version" \
        --cri-socket "$CRI_SOCKET"

    log_info "Initializing Kubernetes control plane..."

    kubeadm init \
        --apiserver-advertise-address="$PRIVATE_IP" \
        --pod-network-cidr="$POD_CIDR" \
        --cri-socket="$CRI_SOCKET" \
        --kubernetes-version="$kubernetes_version"
}

configure_kubectl() {
    local invoking_user="${SUDO_USER:-}"
    local user_home
    local user_group

    if [[ -n "$invoking_user" && "$invoking_user" != "root" ]]; then
        user_home="$(getent passwd "$invoking_user" | cut -d: -f6)"
        user_group="$(id -gn "$invoking_user")"

        [[ -n "$user_home" && -d "$user_home" ]] ||
            fail "Could not identify the invoking user's home directory."

        install -d -m 0755 -o "$invoking_user" -g "$user_group" \
            "$user_home/.kube"

        install -m 0600 -o "$invoking_user" -g "$user_group" \
            /etc/kubernetes/admin.conf "$user_home/.kube/config"

        export KUBECONFIG="$user_home/.kube/config"
    else
        install -d -m 0700 /root/.kube
        install -m 0600 /etc/kubernetes/admin.conf /root/.kube/config
        export KUBECONFIG=/root/.kube/config
    fi

    kubectl cluster-info >/dev/null ||
        fail "Kubernetes API server is not responding."

    log_info "kubectl configuration completed."
}

install_network_plugin() {
    log_info "Step 5/5: Installing Flannel CNI..."

    bash "$KUBERNETES_DIR/networking/flannel.sh"
}

configure_single_node_lab() {
    log_info "Allowing workloads on this single-node control plane..."

    kubectl taint nodes --all \
        node-role.kubernetes.io/control-plane- || true
}

verify_cluster() {
    log_info "Waiting for the control-plane node to become Ready..."

    kubectl wait nodes --all \
        --for=condition=Ready \
        --timeout=300s ||
        fail "Node did not become Ready within 5 minutes."

    log_info "Waiting for CoreDNS..."

    kubectl rollout status deployment/coredns \
        --namespace kube-system \
        --timeout=300s ||
        fail "CoreDNS did not become ready."

    log_info "Cluster nodes:"
    kubectl get nodes -o wide

    log_info "Cluster pods:"
    kubectl get pods -A

    log_info "Kubernetes control-plane installation completed successfully."
}

generate_worker_join_command() {
    log_info "Generating a temporary worker join command..."

    printf '\n'
    printf '%s\n' "============================================================"
    printf '%s\n' " WORKER NODE JOIN COMMAND"
    printf '%s\n' "============================================================"

    kubeadm token create --ttl 24h --print-join-command \
        -- \
        --cri-socket="$CRI_SOCKET"

    printf '%s\n' "============================================================"
    printf '%s\n' "Keep this command private. Do not commit it to GitHub."
    printf '%s\n' "The token expires after 24 hours."
    printf '%s\n' "============================================================"
}

main() {
    require_root
    check_fresh_node
    detect_private_ip
    validate_pod_cidr
    run_shared_installers
    initialize_control_plane
    configure_kubectl
    install_network_plugin
    configure_single_node_lab
    verify_cluster
    generate_worker_join_command
}

main "$@"
