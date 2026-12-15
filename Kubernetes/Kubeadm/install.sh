#!/usr/bin/env bash

set -Eeuo pipefail

# --------------------------------------------------
# Kubernetes Kubeadm Node Installer
# Source: Local official documentation snapshots
# Supported OS: Ubuntu with APT and systemd
# --------------------------------------------------

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KUBERNETES_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

SNAPSHOT_DIR="$KUBERNETES_DIR/monitoring/snapshots"
REPORT_DIR="$KUBERNETES_DIR/reports"

INSTALL_SNAPSHOT="$SNAPSHOT_DIR/kubeadm-installation.txt"
RUNTIME_SNAPSHOT="$SNAPSHOT_DIR/container-runtimes.txt"

log() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

fail() {
    echo -e "${RED}[ERROR]${NC} $1"
    exit 1
}

trap 'fail "Installation failed at line $LINENO. Review the error above."' ERR

# --------------------------------------------------
# 1. Root and operating system checks
# --------------------------------------------------

if [[ "$(id -u)" -ne 0 ]]; then
    fail "Run this installer with sudo."
fi

if [[ ! -f /etc/os-release ]]; then
    fail "Cannot identify the operating system."
fi

source /etc/os-release

if [[ "${ID:-}" != "ubuntu" ]]; then
    fail "This installer currently supports Ubuntu only."
fi

if ! command -v systemctl >/dev/null 2>&1; then
    fail "systemd is required."
fi

if ! command -v apt-get >/dev/null 2>&1; then
    fail "APT package manager is required."
fi

ARCH="$(dpkg --print-architecture)"

case "$ARCH" in
    amd64|arm64)
        ;;
    *)
        fail "Unsupported architecture: $ARCH"
        ;;
esac

log "Operating system: ${PRETTY_NAME:-Ubuntu}"
log "Architecture: $ARCH"

# --------------------------------------------------
# 2. Validate monitoring snapshots and latest report
# --------------------------------------------------

for file in "$INSTALL_SNAPSHOT" "$RUNTIME_SNAPSHOT"; do
    [[ -s "$file" ]] || fail "Required snapshot missing or empty: $file"
done

[[ -d "$REPORT_DIR" ]] || fail "Kubernetes reports directory is missing."

LATEST_REPORT="$(
    find "$REPORT_DIR" -maxdepth 1 -type f \
        -name 'kubernetes-docs-*.md' -printf '%f\n' |
        sort -r | head -n 1
)"

[[ -n "$LATEST_REPORT" ]] || fail "No Kubernetes monitoring report found."

LATEST_REPORT_PATH="$REPORT_DIR/$LATEST_REPORT"

# Do not install using old monitoring data.
REPORT_DATE="${LATEST_REPORT#kubernetes-docs-}"
REPORT_DATE="${REPORT_DATE%.md}"

python3 - "$REPORT_DATE" "$LATEST_REPORT_PATH" <<'PY'
import re
import sys
from datetime import date, datetime, timedelta, timezone
from pathlib import Path

date_text, report_path = sys.argv[1:3]

try:
    report_date = date.fromisoformat(date_text)
except ValueError:
    raise SystemExit("Invalid monitoring report date.")

today = datetime.now(timezone.utc).date()

if report_date > today or today - report_date > timedelta(days=7):
    raise SystemExit("Monitoring report is older than 7 days. Refresh documentation snapshots first.")

content = Path(report_path).read_text(encoding="utf-8")

required = [
    "## kubeadm-installation",
    "## container-runtimes",
    "## cluster-creation",
    "## kubernetes-releases",
]

for section in required:
    if section not in content:
        raise SystemExit(f"Monitoring report is incomplete: {section}")

for match in re.finditer(r"## .+?(?=\n## |\Z)", content, re.S):
    if "Status: **CHECK FAILED**" in match.group():
        raise SystemExit("A documentation check failed. Refresh and review the snapshots.")

print("Monitoring report validation successful.")
PY

log "Monitoring snapshots and report validated."

# --------------------------------------------------
# 3. Detect Kubernetes version from snapshot
# --------------------------------------------------

K8S_VERSION="$(
    python3 - "$INSTALL_SNAPSHOT" <<'PY'
import re
import sys
from pathlib import Path

content = Path(sys.argv[1]).read_text(encoding="utf-8")

patterns = [
    r"installation guide is for Kubernetes\s+(v\d+\.\d+)",
    r"instructions are for Kubernetes\s+(v\d+\.\d+)",
]

versions = []

for pattern in patterns:
    versions.extend(re.findall(pattern, content, re.IGNORECASE))

versions = list(dict.fromkeys(versions))

if len(versions) != 1:
    raise SystemExit(
        "Could not identify one unambiguous Kubernetes minor version "
        "from the installation snapshot."
    )

print(versions[0])
PY
)" || fail "Could not detect Kubernetes version from the snapshot."

[[ "$K8S_VERSION" =~ ^v[0-9]+\.[0-9]+$ ]] ||
    fail "Invalid Kubernetes version detected: $K8S_VERSION"

log "Detected Kubernetes version: $K8S_VERSION"

# --------------------------------------------------
# 4. Validate containerd requirements from snapshot
# --------------------------------------------------

python3 - "$RUNTIME_SNAPSHOT" <<'PY'
import sys
from pathlib import Path

content = Path(sys.argv[1]).read_text(encoding="utf-8")

required = [
    "SystemdCgroup = true",
    "disabled_plugins",
    "containerd",
]

for item in required:
    if item not in content:
        raise SystemExit(
            f"Container runtime snapshot is missing required guidance: {item}"
        )

print("Container runtime requirements validated.")
PY

# --------------------------------------------------
# 5. System requirements
# --------------------------------------------------

RAM_MB="$(awk '/MemTotal/ {print int($2 / 1024)}' /proc/meminfo)"
CPU_COUNT="$(nproc)"

if (( RAM_MB < 1900 )); then
    fail "At least 2 GB RAM is required. Detected: ${RAM_MB} MB"
fi

if (( CPU_COUNT < 2 )); then
    fail "At least 2 CPUs are required. Detected: $CPU_COUNT"
fi

log "RAM: ${RAM_MB} MB | CPUs: $CPU_COUNT"

# --------------------------------------------------
# 6. Disable swap
# --------------------------------------------------

log "Disabling swap..."

swapoff -a

if grep -Eq '^[^#].*[[:space:]]swap[[:space:]]' /etc/fstab; then
    sed -i '/^[^#].*[[:space:]]swap[[:space:]]/s/^/#/' /etc/fstab
fi

# --------------------------------------------------
# 7. Configure kernel modules
# --------------------------------------------------

log "Configuring required kernel modules..."

cat > /etc/modules-load.d/kubernetes.conf <<'EOF'
overlay
br_netfilter
EOF

modprobe overlay
modprobe br_netfilter

# --------------------------------------------------
# 8. Configure network parameters
# --------------------------------------------------

log "Configuring Kubernetes network parameters..."

cat > /etc/sysctl.d/99-kubernetes-cri.conf <<'EOF'
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
EOF

sysctl --system

# --------------------------------------------------
# 9. Install containerd
# --------------------------------------------------

log "Installing containerd and dependencies..."

export DEBIAN_FRONTEND=noninteractive

apt-get update

apt-get install -y \
    ca-certificates \
    curl \
    gpg \
    containerd

command -v containerd >/dev/null 2>&1 ||
    fail "containerd installation could not be verified."

# --------------------------------------------------
# 10. Configure containerd using its own version
# --------------------------------------------------

log "Generating containerd configuration..."

mkdir -p /etc/containerd

containerd config default > /etc/containerd/config.toml

CONTAINERD_VERSION="$(containerd --version)"

log "Detected runtime: $CONTAINERD_VERSION"

python3 - "$CONTAINERD_VERSION" <<'PY'
import re
import sys
from pathlib import Path

version_text = sys.argv[1]
config_path = Path("/etc/containerd/config.toml")
content = config_path.read_text(encoding="utf-8")

match = re.search(r"\b(\d+)\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?\b", version_text)

if not match:
    raise SystemExit("Unable to identify containerd major version.")

major = int(match.group(1))

if major == 1:
    section = '[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options]'
elif major == 2:
    section = "[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runc.options]"
else:
    raise SystemExit(f"Unsupported containerd major version: {major}")

lines = content.splitlines()

# Ensure CRI is not disabled.
for index, line in enumerate(lines):
    if re.match(r"\s*disabled_plugins\s*=", line):
        lines[index] = re.sub(
            r'"cri"|\'cri\'',
            "",
            line
        )

content = "\n".join(lines) + "\n"

if section not in content:
    content += f"\n{section}\n    SystemdCgroup = true\n"
else:
    lines = content.splitlines()
    start = next(
    index for index, line in enumerate(lines)
    if line.strip() == section
)
    end = start + 1

    while end < len(lines):
        if re.match(r"\s*\[", lines[end]):
            break
        end += 1

    section_lines = lines[start + 1:end]
    found = False

    for index, line in enumerate(section_lines):
        if re.match(r"\s*SystemdCgroup\s*=", line):
            section_lines[index] = "    SystemdCgroup = true"
            found = True

    if not found:
        section_lines.append("    SystemdCgroup = true")

    lines[start + 1:end] = section_lines
    content = "\n".join(lines) + "\n"

config_path.write_text(content, encoding="utf-8")

print(f"Configured systemd cgroup driver for containerd {major}.x.")
PY

# Verify CRI and cgroup configuration.
if grep -Eq '^[[:space:]]*disabled_plugins[[:space:]]*=.*cri' \
    /etc/containerd/config.toml; then
    fail "CRI plugin is disabled in containerd configuration."
fi

grep -q 'SystemdCgroup = true' /etc/containerd/config.toml ||
    fail "SystemdCgroup configuration was not found."

systemctl enable --now containerd
systemctl restart containerd

systemctl is-active --quiet containerd ||
    fail "containerd service is not active."

# --------------------------------------------------
# 11. Configure Kubernetes package repository
# --------------------------------------------------

log "Configuring Kubernetes repository for $K8S_VERSION..."

apt-get install -y ca-certificates curl gpg

install -d -m 0755 /etc/apt/keyrings

curl -fsSL \
    "https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/Release.key" |
    gpg --dearmor --yes \
        -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

chmod 0644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg

cat > /etc/apt/sources.list.d/kubernetes.list <<EOF
deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_VERSION}/deb/ /
EOF

# --------------------------------------------------
# 12. Install Kubernetes components
# --------------------------------------------------

log "Installing kubelet, kubeadm and kubectl..."

apt-get update

apt-get install -y kubelet kubeadm kubectl

apt-mark hold kubelet kubeadm kubectl

systemctl enable --now kubelet

# --------------------------------------------------
# 13. Final verification
# --------------------------------------------------

log "Verifying Kubernetes installation..."

for tool in kubelet kubeadm kubectl; do
    command -v "$tool" >/dev/null 2>&1 ||
        fail "$tool installation could not be verified."
done

echo
echo "------------------------------------------"
echo " Kubernetes Node Preparation Completed"
echo "------------------------------------------"

echo "Kubernetes version: $K8S_VERSION"
echo "Container runtime:  $CONTAINERD_VERSION"
echo "kubelet:            $(kubelet --version)"
echo "kubeadm:            $(kubeadm version -o short)"
echo "kubectl:            $(kubectl version --client -o yaml | awk '/gitVersion:/ {print $2; exit}')"
echo "containerd service: $(systemctl is-active containerd)"
echo
echo "Swap disabled:      $(swapon --show | wc -l | awk '{print ($1 == 0) ? "Yes" : "No"}')"
echo
echo "Next step: Initialize a control plane with kubeadm init"
echo "or join a worker using the kubeadm join command."
echo "------------------------------------------"
