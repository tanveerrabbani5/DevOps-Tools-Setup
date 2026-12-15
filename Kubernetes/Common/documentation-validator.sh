#!/usr/bin/env bash
set -Eeuo pipefail

# Shared Kubernetes documentation validation.
# This script must be sourced by the role-specific installers.

COMMON_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
KUBERNETES_DIR="$(cd -- "$COMMON_DIR/.." && pwd)"

SNAPSHOT_DIR="$KUBERNETES_DIR/monitoring/snapshots"
REPORT_DIR="$KUBERNETES_DIR/reports"

REQUIRED_SECTIONS=(
    "kubeadm-installation"
    "container-runtimes"
    "cluster-creation"
    "kubernetes-releases"
)

log_info() {
    printf '[INFO] %s\n' "$1"
}

log_error() {
    printf '[ERROR] %s\n' "$1" >&2
}

validate_documentation() {
    local latest_report
    local report_date
    local report_epoch
    local now_epoch
    local age_days
    local section
    local installation_snapshot

    if [[ ! -d "$REPORT_DIR" ]]; then
        log_error "Documentation report directory not found: $REPORT_DIR"
        return 1
    fi

    latest_report="$(
        find "$REPORT_DIR" -maxdepth 1 -type f \
            -name 'kubernetes-docs-*.md' -printf '%f\n' |
        sort -r |
        head -n 1
    )"

    if [[ -z "$latest_report" ]]; then
        log_error "No Kubernetes documentation report found."
        return 1
    fi

    report_date="${latest_report#kubernetes-docs-}"
    report_date="${report_date%.md}"

    if ! report_epoch="$(date -d "$report_date" +%s 2>/dev/null)"; then
        log_error "Invalid report date: $report_date"
        return 1
    fi

    now_epoch="$(date +%s)"
    age_days=$(( (now_epoch - report_epoch) / 86400 ))

    if (( age_days < 0 || age_days > 7 )); then
        log_error "Documentation report is too old or has a future date: $latest_report"
        log_error "Refresh the documentation snapshots and generate a new report."
        return 1
    fi

    log_info "Using documentation report: $latest_report"

    if grep -q 'CHECK FAILED' "$REPORT_DIR/$latest_report"; then
        log_error "The latest documentation report contains CHECK FAILED."
        return 1
    fi

    for section in "${REQUIRED_SECTIONS[@]}"; do
        if [[ ! -s "$SNAPSHOT_DIR/$section.txt" ]]; then
            log_error "Missing or empty documentation snapshot: $section.txt"
            return 1
        fi
        log_info "Validated snapshot: $section.txt"
    done

    installation_snapshot="$SNAPSHOT_DIR/kubeadm-installation.txt"

    K8S_MINOR_VERSION="$(
        python3 - "$installation_snapshot" <<'PY'
import re
import sys
from pathlib import Path

content = Path(sys.argv[1]).read_text(errors="replace")

patterns = (
    r"installation guide is for Kubernetes\s+(v\d+\.\d+)",
    r"instructions are for Kubernetes\s+(v\d+\.\d+)",
)

for pattern in patterns:
    match = re.search(pattern, content, re.IGNORECASE)
    if match:
        print(match.group(1))
        break
PY
    )"

    if [[ -z "$K8S_MINOR_VERSION" ]]; then
        log_error "Could not detect the Kubernetes minor version from the installation snapshot."
        return 1
    fi

    export K8S_MINOR_VERSION

    log_info "Detected Kubernetes minor version: $K8S_MINOR_VERSION"
    log_info "Documentation validation passed."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    validate_documentation
fi
