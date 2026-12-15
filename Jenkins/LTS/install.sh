
#!/bin/bash

set -Eeuo pipefail

# ============================================================
# Jenkins LTS Installation Automation
# Project      : DevOps Tool Setup
# OS           : Ubuntu 24.04 LTS
# Environment  : AWS EC2
# Java         : OpenJDK 21
# Release      : Jenkins LTS
# Documentation: https://www.jenkins.io/doc/book/installing/linux/
# ============================================================

# -------------------- Configuration -------------------------

readonly JENKINS_REPO="https://pkg.jenkins.io/debian-stable"
readonly JENKINS_KEY_URL="${JENKINS_REPO}/jenkins.io-2026.key"

readonly KEYRING="/etc/apt/keyrings/jenkins-keyring.asc"
readonly REPO_FILE="/etc/apt/sources.list.d/jenkins.list"

readonly EXPECTED_FINGERPRINT="5E386EADB55F01504CAE8BCF7198F4B714ABFC68"

# -------------------- Logging -------------------------------

log() {
    echo -e "\n[INFO] $1"
}

success() {
    echo -e "\n[SUCCESS] $1"
}

error() {
    echo -e "\n[ERROR] $1" >&2
    exit 1
}

# -------------------- Error Handling ------------------------

trap 'error "Installation failed at line $LINENO. Check the error above."' ERR

# -------------------- 1. Root Privileges --------------------

if [[ "${EUID}" -ne 0 ]]; then
    error "Please execute using sudo."
fi

# -------------------- 2. OS Detection -----------------------

log "Checking operating system..."

if [[ ! -f /etc/os-release ]]; then
    error "Cannot identify operating system."
fi

source /etc/os-release

if [[ "${ID}" != "ubuntu" || "${VERSION_ID}" != "24.04" ]]; then
    error "Only Ubuntu 24.04 LTS is supported by this script."
fi

success "Ubuntu 24.04 LTS detected."

# -------------------- 3. Existing Installation Check --------

if dpkg-query -W -f='${db:Status-Status}' jenkins 2>/dev/null \
    | grep -qx "installed"; then

    log "Jenkins is already installed."

    dpkg-query -W -f='Installed version: ${Version}\n' jenkins

    log "No changes made to the existing Jenkins installation."
    exit 0
fi

# -------------------- 4. Update APT -------------------------

log "Updating Ubuntu package indexes..."

apt-get update

# -------------------- 5. Install Dependencies ---------------

log "Installing Java 21 and required dependencies..."

export DEBIAN_FRONTEND=noninteractive

apt-get install -y \
    ca-certificates \
    curl \
    fontconfig \
    gnupg \
    openjdk-21-jre

unset DEBIAN_FRONTEND

# -------------------- 6. Verify Java ------------------------

log "Verifying Java installation..."

if ! java -version 2>&1 | grep -q '"21'; then
    error "Java 21 verification failed."
fi

java -version

success "Java 21 installed successfully."

# -------------------- 7. Prepare APT Keyring ---------------

log "Preparing Jenkins repository keyring..."

install -d -m 0755 /etc/apt/keyrings

TEMP_KEY="$(mktemp)"

cleanup() {
    rm -f "${TEMP_KEY}"
}

trap cleanup EXIT

# -------------------- 8. Download Signing Key ---------------

log "Downloading official Jenkins LTS signing key..."

curl -fsSL --retry 3 \
    "${JENKINS_KEY_URL}" \
    -o "${TEMP_KEY}"

# -------------------- 9. Verify Signing Key -----------------

log "Verifying Jenkins signing-key fingerprint..."

ACTUAL_FINGERPRINT="$(
    gpg --show-keys --with-colons "${TEMP_KEY}" |
    awk -F: '$1 == "fpr" { print $10; exit }'
)"

if [[ "${ACTUAL_FINGERPRINT}" != "${EXPECTED_FINGERPRINT}" ]]; then
    error "Jenkins signing-key fingerprint does not match."
fi

install -m 0644 "${TEMP_KEY}" "${KEYRING}"

success "Jenkins signing key verified successfully."

# -------------------- 10. Configure LTS Repository ----------

log "Configuring Jenkins LTS repository..."

printf 'deb [signed-by=%s] %s binary/\n' \
    "${KEYRING}" "${JENKINS_REPO}" \
    > "${REPO_FILE}"

# -------------------- 11. Refresh Package Index -------------

log "Refreshing package indexes..."

apt-get update

# -------------------- 12. Install Jenkins -------------------

log "Checking Jenkins package availability..."

JENKINS_VERSION="$(
    apt-cache policy jenkins |
    awk '/Candidate:/ { print $2 }'
)"

if [[ -z "${JENKINS_VERSION}" || "${JENKINS_VERSION}" == "(none)" ]]; then
    error "No Jenkins LTS package is available."
fi

log "Installing Jenkins LTS version: ${JENKINS_VERSION}"

export DEBIAN_FRONTEND=noninteractive

apt-get install -y jenkins

unset DEBIAN_FRONTEND

# -------------------- 13. Enable Jenkins Service ------------

log "Enabling Jenkins systemd service..."

systemctl enable jenkins

# -------------------- 14. Start Jenkins ---------------------

log "Starting Jenkins..."

systemctl start jenkins

# -------------------- 15. Verify Jenkins --------------------

log "Checking Jenkins service status..."

if ! systemctl is-active --quiet jenkins; then
    systemctl status jenkins --no-pager || true
    journalctl -u jenkins -n 50 --no-pager || true

    error "Jenkins service failed to start."
fi

INSTALLED_VERSION="$(
    dpkg-query -W -f='${Version}' jenkins
)"

JAVA_VERSION="$(
    java -version 2>&1 | head -n 1
)"

# -------------------- 16. Installation Summary --------------

echo
echo "============================================================"
echo "          JENKINS LTS INSTALLATION COMPLETED"
echo "============================================================"

echo "Operating System : Ubuntu ${VERSION_ID}"
echo "Java Version     : ${JAVA_VERSION}"
echo "Jenkins Version  : ${INSTALLED_VERSION}"
echo "Service Status   : $(systemctl is-active jenkins)"
echo "Service Enabled  : $(systemctl is-enabled jenkins)"
echo "Default Port     : 8080"

echo "============================================================"

echo
echo "Initial Administrator Password:"
echo "sudo cat /var/lib/jenkins/secrets/initialAdminPassword"

echo
echo "Jenkins URL:"
echo "http://YOUR_EC2_PUBLIC_IP:8080"

echo
echo "IMPORTANT:"
echo "Configure EC2 Security Group TCP 8080."
echo "Restrict inbound access to your trusted IP."
echo "Do not expose Jenkins publicly without proper security."

echo
success "Jenkins LTS installation completed successfully!"
