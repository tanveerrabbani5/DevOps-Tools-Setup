#!/usr/bin/env bash
set -Eeuo pipefail

# Install the official Flannel CNI on an initialized Kubernetes cluster.
# POD_CIDR is the cluster-wide network; each node receives a smaller subnet.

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

validate_cluster_cidr() {
    python3 - "$POD_CIDR" <<'PY'
import ipaddress
import sys

try:
    network = ipaddress.ip_network(sys.argv[1], strict=True)
except ValueError as exc:
    raise SystemExit(f"Invalid cluster Pod CIDR: {exc}")

if not isinstance(network, ipaddress.IPv4Network):
    raise SystemExit("This Flannel installer currently supports IPv4 only.")

if network.prefixlen != 16:
    raise SystemExit(
        f"Expected the configured Flannel cluster network to be /16; got {network}."
    )

print(f"[INFO] Cluster Pod network is valid: {network}")
PY
}

wait_for_node_cidrs() {
    local timeout_seconds=120
    local deadline=$((SECONDS + timeout_seconds))
    local nodes_json

    log_info "Waiting for Kubernetes to allocate a Pod subnet to every node..."

    while (( SECONDS < deadline )); do
        if nodes_json="$(kubectl get nodes -o json 2>/dev/null)" &&
            printf '%s' "$nodes_json" |
                python3 -c '
import json, sys
try:
    nodes = json.load(sys.stdin).get("items", [])
    sys.exit(0 if nodes and all(n.get("spec", {}).get("podCIDR") for n in nodes) else 1)
except Exception:
    sys.exit(1)
'; then
            break
        fi

        sleep 2
    done

    nodes_json="$(kubectl get nodes -o json)" ||
        fail "Could not retrieve Kubernetes node information."

    if ! printf '%s' "$nodes_json" |
        python3 -c '
import json, sys
try:
    nodes = json.load(sys.stdin).get("items", [])
    sys.exit(0 if nodes and all(n.get("spec", {}).get("podCIDR") for n in nodes) else 1)
except Exception:
    sys.exit(1)
'; then
        log_error "No Pod CIDR was assigned to every node within ${timeout_seconds} seconds."
        kubectl get nodes -o wide || true
        if [[ -r /etc/kubernetes/manifests/kube-controller-manager.yaml ]]; then
            log_error "Relevant kube-controller-manager arguments:"
            grep -E -- '--allocate-node-cidrs|--cluster-cidr' \
                /etc/kubernetes/manifests/kube-controller-manager.yaml || true
        fi
        fail "Check that kubeadm init used --pod-network-cidr=$POD_CIDR and that kube-controller-manager has node CIDR allocation enabled. See https://github.com/flannel-io/flannel/blob/master/Documentation/troubleshooting.md"
    fi

    # A node's podCIDR is a subnet carved out of the cluster-wide Pod CIDR.
    # Do not compare it for equality with the cluster-wide CIDR.
    NODES_JSON="$nodes_json" python3 - "$POD_CIDR" <<'PY'
import ipaddress
import json
import os
import sys

cluster = ipaddress.ip_network(sys.argv[1], strict=True)
nodes = json.loads(os.environ["NODES_JSON"])["items"]
allocated = []

for node in nodes:
    name = node.get("metadata", {}).get("name", "<unknown>")
    value = node.get("spec", {}).get("podCIDR")

    if not value:
        raise SystemExit(f"Node {name} does not have a Pod CIDR.")

    try:
        subnet = ipaddress.ip_network(value, strict=True)
    except ValueError as exc:
        raise SystemExit(f"Node {name} has an invalid Pod CIDR {value!r}: {exc}")

    if not isinstance(subnet, ipaddress.IPv4Network) or not subnet.subnet_of(cluster):
        raise SystemExit(
            f"Node {name} Pod CIDR {subnet} is not contained in cluster network {cluster}."
        )

    for other_name, other_subnet in allocated:
        if subnet.overlaps(other_subnet):
            raise SystemExit(
                f"Overlapping node Pod CIDRs: {name}={subnet}, "
                f"{other_name}={other_subnet}."
            )

    allocated.append((name, subnet))
    print(f"[INFO] Node {name} Pod CIDR: {subnet}")

print(f"[INFO] All node Pod CIDRs are allocated within cluster network {cluster}.")
PY
}

download_flannel_manifest() {
    log_info "Downloading the official Flannel release manifest..."

    curl --fail --silent --show-error --location \
        "$FLANNEL_MANIFEST_URL" \
        --output "$MANIFEST_FILE"

    [[ -s "$MANIFEST_FILE" ]] ||
        fail "Flannel manifest download failed."

    grep -Fq '"Network": "'"$POD_CIDR"'"' "$MANIFEST_FILE" ||
        fail "Flannel manifest network does not match cluster Pod CIDR $POD_CIDR."

    log_info "Official Flannel manifest downloaded; cluster Pod CIDR matches."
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

    command -v python3 >/dev/null 2>&1 ||
        fail "python3 is required for CIDR validation."

    configure_kubeconfig
    validate_cluster_cidr
    wait_for_node_cidrs
    download_flannel_manifest
    install_flannel
    verify_flannel
}

main "$@"
