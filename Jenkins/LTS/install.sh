#!/usr/bin/env bash

set -Eeuo pipefail

# Jenkins LTS installer for Ubuntu

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

log() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
    exit 1
}

# Check root permission
if [[ "$(id -u)" -ne 0 ]]; then
    error "Run this script with sudo."
fi

# Detect operating system
source /etc/os-release

if [[ "${ID:-}" != "ubuntu" ]]; then
    error "This installer supports Ubuntu Linux only."
fi

if ! command -v systemctl >/dev/null 2>&1; then
    error "systemd is required to manage Jenkins."
fi

log "Detected Ubuntu ${VERSION_ID:-unknown}"
log "Updating package lists..."

apt-get update

# Install required tools
apt-get install -y ca-certificates curl gnupg fontconfig

# Select an available supported Java version
JAVA_PACKAGE=""

for package in openjdk-21-jre openjdk-25-jre; do
    candidate=$(apt-cache policy "$package" |
        awk '/Candidate:/ {print $2; exit}')

    if [[ -n "$candidate" && "$candidate" != "(none)" ]]; then
        JAVA_PACKAGE="$package"
        break
    fi
done

if [[ -z "$JAVA_PACKAGE" ]]; then
    error "Java 21 or Java 25 is unavailable in this Ubuntu version's configured repositories."
fi

log "Installing $JAVA_PACKAGE..."
apt-get install -y "$JAVA_PACKAGE"

java -version

# Configure official Jenkins LTS repository
KEYRING="/etc/apt/keyrings/jenkins-keyring.asc"
KEY_TEMP=$(mktemp)

trap 'rm -f "$KEY_TEMP"' EXIT

log "Downloading Jenkins signing key..."

curl -fsSL \
    https://pkg.jenkins.io/debian-stable/jenkins.io-2026.key \
    -o "$KEY_TEMP"

# Verify Jenkins signing key fingerprint
EXPECTED_FINGERPRINT="5E386EADB55F01504CAE8BCF7198F4B714ABFC68"

ACTUAL_FINGERPRINT=$(gpg --show-keys --with-colons "$KEY_TEMP" |
    awk -F: '$1 == "fpr" {print $10; exit}')

if [[ "$ACTUAL_FINGERPRINT" != "$EXPECTED_FINGERPRINT" ]]; then
    error "Jenkins signing key verification failed."
fi

install -d -m 0755 /etc/apt/keyrings
install -m 0644 "$KEY_TEMP" "$KEYRING"

echo "deb [signed-by=$KEYRING] https://pkg.jenkins.io/debian-stable binary/" \
    > /etc/apt/sources.list.d/jenkins.list

# Install Jenkins LTS
log "Updating Jenkins repository..."

apt-get update

log "Installing Jenkins LTS..."

apt-get install -y jenkins

# Start Jenkins
log "Starting Jenkins service..."

systemctl enable --now jenkins

# Verify installation
if systemctl is-active --quiet jenkins; then
    echo
    echo -e "${GREEN}Jenkins installed successfully!${NC}"
    echo "Jenkins URL: http://YOUR_EC2_PUBLIC_IP:8080"
    echo
    echo "Initial administrator password:"
    echo "sudo cat /var/lib/jenkins/secrets/initialAdminPassword"
else
    error "Jenkins installation completed, but the service is not running. Check: journalctl -u jenkins"
fi
