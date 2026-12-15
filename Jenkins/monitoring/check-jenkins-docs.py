
#!/usr/bin/env python3

"""
Jenkins Official Documentation Monitor

Purpose:
    Fetch official Jenkins documentation.
    Compare it with previously saved snapshots.
    Generate a daily Markdown report.
    Detect documentation changes without modifying install.sh.

Python:
    Standard library only. No external dependencies.
"""

from datetime import datetime, timezone
from difflib import unified_diff
from html.parser import HTMLParser
from pathlib import Path
from urllib.request import Request, urlopen
import re
import sys



# ============================================================
# CONFIGURATION
# ============================================================

# Jenkins parent directory
JENKINS_DIR = Path(__file__).resolve().parents[1]

# All Jenkins monitoring data stays inside Jenkins/
SNAPSHOT_DIR = JENKINS_DIR / "monitoring" / "snapshots"
REPORT_DIR = JENKINS_DIR / "reports"


SOURCES = {
    "linux-installation": (
        "https://www.jenkins.io/doc/book/installing/linux/"
    ),
    "linux-upgrade": (
        "https://www.jenkins.io/doc/book/upgrading/linux/"
    ),
    "lts-upgrade-guide": (
        "https://www.jenkins.io/doc/upgrade-guide/"
    ),
    "debian-lts-repository": (
        "https://pkg.jenkins.io/debian-stable/"
    ),
}

USER_AGENT = "DevOps-Tool-Setup-Jenkins-Monitor/1.0"


# ============================================================
# HTML CONTENT EXTRACTION
# ============================================================

class TextExtractor(HTMLParser):

    EXCLUDED_TAGS = {"script", "style", "noscript", "svg"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []
        self.excluded_depth = 0
        self.excluded_tags = []

    def handle_starttag(self, tag, attrs):

        if self.excluded_depth:
            if tag in self.EXCLUDED_TAGS:
                self.excluded_depth += 1
                self.excluded_tags.append(tag)
            return

        if tag in self.EXCLUDED_TAGS:
            self.excluded_depth = 1
            self.excluded_tags.append(tag)

    def handle_endtag(self, tag):

        if not self.excluded_depth:
            return

        if tag in self.EXCLUDED_TAGS and tag in self.excluded_tags:
            self.excluded_tags.pop()
            self.excluded_depth -= 1

    def handle_data(self, data):

        if self.excluded_depth:
            return

        cleaned = re.sub(r"\s+", " ", data).strip()

        if cleaned:
            self.parts.append(cleaned)

    def get_text(self):
        return "\n".join(self.parts)


# ============================================================
# FETCH OFFICIAL DOCUMENTATION
# ============================================================

def fetch_documentation(url):

    request = Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "text/html",
        },
    )

    with urlopen(request, timeout=30) as response:

        if response.status != 200:
            raise RuntimeError(
                f"Unexpected HTTP status: {response.status}"
            )

        content_type = response.headers.get(
            "Content-Type", ""
        )

        if "text/html" not in content_type.lower():
            raise RuntimeError(
                f"Unexpected content type: {content_type}"
            )

        html = response.read().decode(
            "utf-8",
            errors="replace"
        )

    parser = TextExtractor()
    parser.feed(html)

    content = parser.get_text()

    if len(content) < 100:
        raise RuntimeError(
            "Extracted documentation is unexpectedly short."
        )

    return content


# ============================================================
# COMPARE DOCUMENTATION
# ============================================================

def compare_documentation(name, current_content):

    snapshot = SNAPSHOT_DIR / f"{name}.txt"

    if not snapshot.exists():

        return {
            "name": name,
            "status": "BASELINE CREATED",
            "diff": [],
        }

    previous_content = snapshot.read_text(
        encoding="utf-8"
    )

    if previous_content == current_content:

        return {
            "name": name,
            "status": "UNCHANGED",
            "diff": [],
        }

    differences = list(
        unified_diff(
            previous_content.splitlines(),
            current_content.splitlines(),
            fromfile=f"{name}/previous",
            tofile=f"{name}/current",
            lineterm="",
        )
    )

    return {
        "name": name,
        "status": "CHANGES DETECTED",
        "diff": differences,
    }


# ============================================================
# GENERATE MARKDOWN REPORT
# ============================================================

def generate_report(results, checked_at):

    report = [
        "# Jenkins Official Documentation Monitoring Report",
        "",
        f"**Checked at (UTC):** {checked_at.isoformat()}",
        "",
        "## Official sources checked",
        "",
    ]

    for name, url in SOURCES.items():

        report.append(f"- [{name}]({url})")

    report.extend([
        "",
        "## Monitoring results",
        "",
        "| Documentation | Status |",
        "|---|---|",
    ])

    for result in results:

        report.append(
            f"| {result['name']} | {result['status']} |"
        )

    for result in results:

        if result["diff"]:

            report.extend([
                "",
                f"## Changes: {result['name']}",
                "",
                "```diff",
            ])

            report.extend(result["diff"][:200])

            report.extend([
                "```",
                "",
            ])

    report.extend([
        "",
        "## Automated maintenance policy",
        "",
        "- Documentation is fetched from official sources.",
        "- Previous snapshots are compared with current content.",
        "- Changes are recorded in this report.",
        "- Unavailable sources cause the monitoring run to fail.",
        "- No snapshot is replaced if any source fetch fails.",
        "- Jenkins installation scripts are not modified.",
        "- Documentation changes do not automatically authorize",
        "  executable installation command changes.",
        "",
        "## Result",
        "",
    ])

    if any(
        item["status"] == "CHANGES DETECTED"
        for item in results
    ):

        report.append(
            "**Changes detected. Review the recorded differences.**"
        )

    elif all(
        item["status"] == "UNCHANGED"
        for item in results
    ):

        report.append(
            "**No documentation changes detected.**"
        )

    else:

        report.append(
            "**Initial documentation baseline created.**"
        )

    return "\n".join(report) + "\n"


# ============================================================
# MAIN
# ============================================================

def main():

    checked_at = datetime.now(timezone.utc)

    print("=" * 60)
    print("JENKINS OFFICIAL DOCUMENTATION MONITOR")
    print("=" * 60)

    SNAPSHOT_DIR.mkdir(
        parents=True,
        exist_ok=True
    )

    REPORT_DIR.mkdir(
        parents=True,
        exist_ok=True
    )

    fetched_documents = {}

    # Fetch every source before changing snapshots.
    for name, url in SOURCES.items():

        print(f"\n[INFO] Fetching: {name}")

        try:

            fetched_documents[name] = fetch_documentation(url)

            print(f"[SUCCESS] Retrieved: {name}")

        except Exception as exc:

            print(
                f"[ERROR] Failed to retrieve {name}: {exc}",
                file=sys.stderr,
            )

            print(
                "[ERROR] No snapshots have been modified.",
                file=sys.stderr,
            )

            return 1

    # Compare all sources before writing snapshots.
    results = []

    for name, content in fetched_documents.items():

        result = compare_documentation(name, content)

        results.append(result)

        print(
            f"[INFO] {name}: {result['status']}"
        )

    # Prepare report.
    report_content = generate_report(
        results,
        checked_at
    )

    report_date = checked_at.strftime("%Y-%m-%d")

    report_file = (
        REPORT_DIR / f"jenkins-docs-{report_date}.md"
    )

    # Save new snapshots after all sources were fetched.
    for name, content in fetched_documents.items():

        snapshot = SNAPSHOT_DIR / f"{name}.txt"

        temporary_file = snapshot.with_suffix(".tmp")

        temporary_file.write_text(
            content + "\n",
            encoding="utf-8",
        )

        temporary_file.replace(snapshot)

    report_file.write_text(
        report_content,
        encoding="utf-8",
    )

    print("\n" + "=" * 60)
    print("[SUCCESS] Monitoring completed.")
    print(f"[INFO] Report: {report_file}")
    print("[INFO] Installation script was not modified.")
    print("=" * 60)

    return 0


if __name__ == "__main__":
    sys.exit(main())
