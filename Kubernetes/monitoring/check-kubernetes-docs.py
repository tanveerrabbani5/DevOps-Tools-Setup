#!/usr/bin/env python3

import hashlib
import re
import urllib.request
from datetime import datetime, timezone
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SNAPSHOTS = ROOT / "snapshots"
REPORTS = ROOT.parent / "reports"

PAGES = {
    "kubeadm-installation": "https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/install-kubeadm/",
    "container-runtimes": "https://kubernetes.io/docs/setup/production-environment/container-runtimes/",
    "cluster-creation": "https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/create-cluster-kubeadm/",
    "kubernetes-releases": "https://kubernetes.io/releases/",
}

class TextExtractor(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts = []
        self.skip = 0

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style", "noscript", "svg"):
            self.skip += 1

    def handle_endtag(self, tag):
        if tag in ("script", "style", "noscript", "svg") and self.skip:
            self.skip -= 1

    def handle_data(self, data):
        if not self.skip:
            value = re.sub(r"\s+", " ", data).strip()
            if value:
                self.parts.append(value)

def fetch_page(url):
    request = urllib.request.Request(
        url,
        headers={"User-Agent": "DevOps-Tools-Setup-Documentation-Monitor/1.0"}
    )
    with urllib.request.urlopen(request, timeout=30) as response:
        html = response.read().decode("utf-8", errors="replace")

    parser = TextExtractor()
    parser.feed(html)
    return "\n".join(parser.parts) + "\n"

def main():
    SNAPSHOTS.mkdir(parents=True, exist_ok=True)
    REPORTS.mkdir(parents=True, exist_ok=True)

    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    report = [
        "# Kubernetes Documentation Monitoring Report",
        "",
        f"- Date (UTC): {today}",
        "- Source: Official Kubernetes documentation",
        "",
    ]

    failures = 0

    for name, url in PAGES.items():
        snapshot = SNAPSHOTS / f"{name}.txt"
        print(f"Checking: {name}")

        try:
            content = fetch_page(url)
            new_hash = hashlib.sha256(content.encode()).hexdigest()

            if snapshot.exists():
                old_content = snapshot.read_text(encoding="utf-8")
                old_hash = hashlib.sha256(old_content.encode()).hexdigest()
                status = "CHANGED" if old_hash != new_hash else "NO CHANGE"
            else:
                status = "NEW SNAPSHOT"

            snapshot.write_text(content, encoding="utf-8")

            report.extend([
                f"## {name}",
                f"- Status: **{status}**",
                f"- URL: {url}",
                f"- SHA-256: `{new_hash}`",
                "",
            ])
            print(f"  {status}")

        except Exception as error:
            failures += 1
            report.extend([
                f"## {name}",
                "- Status: **CHECK FAILED**",
                f"- URL: {url}",
                f"- Error: `{error}`",
                "",
            ])
            print(f"  ERROR: {error}")

    report.extend([
        "## Summary",
        f"- Pages checked: {len(PAGES)}",
        f"- Failed checks: {failures}",
        "",
        "> A detected change means the page content changed. Review the official page before modifying any installation script.",
    ])

    report_path = REPORTS / f"kubernetes-docs-{today}.md"
    report_path.write_text("\n".join(report) + "\n", encoding="utf-8")

    print(f"\nReport saved: {report_path}")
    print(f"Snapshots saved: {SNAPSHOTS}")

    if failures:
        raise SystemExit(1)

if __name__ == "__main__":
    main()
