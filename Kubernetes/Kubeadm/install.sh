
#!/usr/bin/env bash

set -Eeuo pipefail

# ============================================================
# Kubernetes Kubeadm Installation Script
# Platform: Ubuntu Linux
# Runtime: containerd
# Kubernetes: v1.37
# Purpose: Prepare control-plane and worker nodes
# ============================================================

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

K8S_VERSION="v1.37"

log() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
    exit 1
}

trap 'error "Installation failed at line $LINENO. Check the error above."' ERR

# ------------------------------------------------------------
# 1. Root Permission Check
# ------------------------------------------------------------

if [[ "$(id -u)" -ne 0 ]]; then
    error "Run this script using sudo."
fi

# ------------------------------------------------------------
# 2. Operating System Detection
# ------------------------------------------------------------

if [[ ! -f /etc/os-release ]]; then
    error "Cannot identify the operating system."
fi

source /etc/os-release

if [[ "${ID:-}" != "ubuntu" ]]; then
    error "This installer supports Ubuntu only."
fi

if ! command -v systemctl >/dev/null 2>&1; then
    error "systemd is required."
fi

log "Detected operating system: ${PRETTY_NAME}"
log "Preparing Kubernetes node..."

# ------------------------------------------------------------
# 3. Disable Swap
# ------------------------------------------------------------

log "Disabling swap..."

swapoff -a

if grep -Eq '^[^#].*\sswap\s' /etc/fstab; then
    cp /etc/fstab "/etc/fstab.backup.$(date +%Y%m%d%H%M%S)"
    sed -i -E '/^[^#].*\sswap\s/s/^/#/' /etc/fstab
fi

# ------------------------------------------------------------
# 4. Configure Kernel Modules
# ------------------------------------------------------------

log "Configuring required kernel modules..."

cat > /etc/modules-load.d/kubernetes.conf <<EOF
overlay
br_netfilter
EOF

modprobe overlay
modprobe br_netfilter

# ------------------------------------------------------------
# 5. Configure Network Parameters
# ------------------------------------------------------------

log "Configuring Kubernetes networking parameters..."

cat > /etc/sysctl.d/99-kubernetes-cri.conf <<EOF
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
EOF

sysctl --system

# ------------------------------------------------------------
# 6. Install Dependencies
# ------------------------------------------------------------

log "Updating APT package information..."

apt-get update

log "Installing required dependencies..."

apt-get install -y \
    ca-certificates \
    curl \
    gpg \
    containerd

# ------------------------------------------------------------
# 7. Configure containerd
# ------------------------------------------------------------

log "Configuring containerd..."

mkdir -p /etc/containerd

if [[ -f /etc/containerd/config.toml ]]; then
    cp /etc/containerd/config.toml \
       "/etc/containerd/config.toml.backup.$(date +%Y%m%d%H%M%S)"
fi

containerd config default > /etc/containerd/config.toml

# Enable systemd cgroup driver for containerd 1.x or 2.x.
python3 - <<'PY'
from pathlib import Path
import re

path = Path("/etc/containerd/config.toml")
config = path.read_text()

if 'version = 3' in config:
    section = (
        r'(\[plugins\."io\.containerd\.cri\.v1\.runtime"'
        r'\.containerd\.runtimes\.runc\.options\]\s*\n)'
    )
else:
    section = (
        r'(\[plugins\."io\.containerd\.grpc\.v1\.cri"'
        r'\.containerd\.runtimes\.runc\.options\]\s*\n)'
    )

match = re.search(section, config)

if not match:
    raise SystemExit(
        "Could not find the containerd runc options section. "
        "Review the containerd configuration manually."
    )

start = match.end()
next_section = re.search(r'^\[', config[start:], re.MULTILINE)
end = start + next_section.start() if next_section else len(config)

block = config[start:end]

if re.search(r'^\s*SystemdCgroup\s*=', block, re.MULTILINE):
    block = re.sub(
        r'^\s*SystemdCgroup\s*=.*$',
        '    SystemdCgroup = true',
        block,
        flags=re.MULTILINE
    )
else:
    block = block.rstrip() + '\n    SystemdCgroup = true\n'

config = config[:start] + block + config[end:]
path.write_text(config)
PY

# Verify CRI is not disabled.
if grep -Eq 'disabled_plugins.*cri' /etc/containerd/config.toml; then
    error "containerd CRI plugin appears to be disabled. Review config.toml."
fi

systemctl enable --now containerd
systemctl restart containerd

# ------------------------------------------------------------
# 8. Configure Kubernetes APT Repository
# ------------------------------------------------------------

log "Configuring official Kubernetes ${K8S_VERSION} repository..."

install -m 0755 -d /etc/apt/keyrings

curl -fsSL \
    "https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/Release.key" \
    | gpg --dearmor --yes \
    -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

chmod 644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg

cat > /etc/apt/sources.list.d/kubernetes.list <<EOF
deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/ /
EOF

chmod 644 /etc/apt/sources.list.d/kubernetes.list

# ------------------------------------------------------------
# 9. Install Kubernetes Components
# ------------------------------------------------------------

log "Installing kubelet, kubeadm and kubectl..."

apt-get update

apt-get install -y kubelet kubeadm kubectl

apt-mark hold kubelet kubeadm kubectl

# ------------------------------------------------------------
# 10. Enable Kubernetes Services
# ------------------------------------------------------------

log "Enabling Kubernetes services..."

systemctl enable containerd
systemctl enable kubelet

# ------------------------------------------------------------
# 11. Verify Installation
# ------------------------------------------------------------

log "Verifying installed components..."

echo
echo "Containerd:"
containerd --version

echo
echo "Kubeadm:"
kubeadm version -o short

echo
echo "Kubelet:"
kubelet --version

echo
echo "Kubectl:"
kubectl version --client

echo
echo "Containerd service:"
systemctl is-active containerd

echo
echo "Kubernetes package holds:"
apt-mark showhold

# ------------------------------------------------------------
# 12. Installation Complete
# ------------------------------------------------------------

echo
log "Kubernetes node preparation completed successfully!"

echo
echo "Next steps:"
echo "1. For a control-plane node, initialize using kubeadm init."
echo "2. Configure kubectl using the instructions from kubeadm init."
echo "3. Generate a worker join command using kubeadm token create --print-join-command."
echo "4. Run the generated join command on worker nodes."
echo
warn "A CNI network plugin must be installed before the cluster is fully operational."
warn "This script does not initialize or join a Kubernetes cluster."
