
# Jenkins LTS Automation

Automated Jenkins LTS installation and official documentation monitoring for Ubuntu 24.04 LTS on AWS EC2.

## Project Structure

```text
Jenkins/
├── LTS/
│   └── install.sh
├── monitoring/
│   ├── check-jenkins-docs.py
│   └── snapshots/
├── reports/
└── README.md
```

## Requirements

- Ubuntu 24.04 LTS
- sudo privileges
- Internet connectivity
- OpenJDK 21
- APT package manager
- systemd

## Jenkins LTS Installation

Navigate to the repository:

```bash
cd ~/DevOps-Tool-Setup
```

Make the script executable:

```bash
chmod +x Jenkins/LTS/install.sh
```

Validate Bash syntax:

```bash
bash -n Jenkins/LTS/install.sh
```

Install Jenkins:

```bash
sudo bash Jenkins/LTS/install.sh
```

## Verify Jenkins

Check the service:

```bash
sudo systemctl status jenkins
```

Check the installed version:

```bash
jenkins --version
```

Check Java:

```bash
java -version
```

Retrieve the initial administrator password:

```bash
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
```

## Access Jenkins

Open:

```text
http://YOUR_EC2_PUBLIC_IP:8080
```

Configure your AWS EC2 Security Group to allow TCP port 8080 only from your trusted IP address.

Do not expose Jenkins directly to the public internet without appropriate security controls.

## Documentation Monitoring

The monitoring script checks official Jenkins sources:

- https://www.jenkins.io/doc/book/installing/linux/
- https://www.jenkins.io/doc/book/upgrading/linux/
- https://www.jenkins.io/doc/upgrade-guide/
- https://pkg.jenkins.io/debian-stable/

Run manually:

```bash
python3 Jenkins/monitoring/check-jenkins-docs.py
```

### Monitoring Locations

Documentation snapshots:

```text
Jenkins/monitoring/snapshots/
```

Monitoring reports:

```text
Jenkins/reports/
```

## Daily GitHub Actions Automation

Workflow:

```text
.github/workflows/jenkins-daily-check.yml
```

Scheduled execution:

- Every day at 08:00 AM IST.
- Manual execution through GitHub Actions.

The workflow:

1. Fetches official Jenkins documentation.
2. Compares current documentation against saved snapshots.
3. Detects documentation changes.
4. Generates monitoring reports.
5. Commits and pushes changed snapshots and reports.

Installation scripts are not automatically rewritten based on documentation differences.

## Important Notes

- The installation script targets Ubuntu 24.04 LTS.
- Jenkins LTS packages are obtained from the official Jenkins APT repository.
- The installation script does not automatically reboot the EC2 instance.
- The documentation monitor does not install or upgrade Jenkins.
- Monitoring failures must be investigated rather than treated as successful checks.

## Official Documentation

- [Jenkins Linux Installation](https://www.jenkins.io/doc/book/installing/linux/)
- [Jenkins Linux Upgrade](https://www.jenkins.io/doc/book/upgrading/linux/)
- [Jenkins Download](https://www.jenkins.io/download/)
- [Jenkins Java Support Policy](https://www.jenkins.io/doc/book/platform-information/support-policy-java/)

---

Maintained as part of the DevOps Tool Setup project.
