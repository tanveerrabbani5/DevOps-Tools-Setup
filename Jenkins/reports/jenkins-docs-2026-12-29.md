# Jenkins Official Documentation Monitoring Report

**Checked at (UTC):** 2026-12-29T09:55:06.952094+00:00

## Official sources checked

- [linux-installation](https://www.jenkins.io/doc/book/installing/linux/)
- [linux-upgrade](https://www.jenkins.io/doc/book/upgrading/linux/)
- [lts-upgrade-guide](https://www.jenkins.io/doc/upgrade-guide/)
- [debian-lts-repository](https://pkg.jenkins.io/debian-stable/)

## Monitoring results

| Documentation | Status |
|---|---|
| linux-installation | CHANGES DETECTED |
| linux-upgrade | CHANGES DETECTED |
| lts-upgrade-guide | CHANGES DETECTED |
| debian-lts-repository | CHANGES DETECTED |

## Changes: linux-installation

```diff
--- linux-installation/previous
+++ linux-installation/current
@@ -239,7 +239,7 @@
 sudo
 dnf
 install
-fontconfig java-21-openjdk
+fontconfig java-25-openjdk
 sudo
 dnf
 install
@@ -262,7 +262,7 @@
 sudo
 dnf
 install
-fontconfig java-21-openjdk
+fontconfig java-25-openjdk
 sudo
 dnf
 install
```


## Automated maintenance policy

- Documentation is fetched from official sources.
- Previous snapshots are compared with current content.
- Changes are recorded in this report.
- Unavailable sources cause the monitoring run to fail.
- No snapshot is replaced if any source fetch fails.
- Jenkins installation scripts are not modified.
- Documentation changes do not automatically authorize
  executable installation command changes.

## Result

**Changes detected. Review the recorded differences.**
