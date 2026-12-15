# Jenkins LTS – Installation & Setup Guide

A reusable Jenkins LTS installation script for Ubuntu Linux servers running on AWS EC2.

## 1. Overview

This directory contains the Jenkins LTS installation script and related documentation monitoring resources.

The installation script automatically detects Ubuntu, checks for an available supported Java version, configures the official Jenkins LTS repository, installs Jenkins, and starts the service.

### Features

- Supports multiple Ubuntu versions when compatible dependencies are available.
- Automatically detects the Ubuntu version.
- Installs OpenJDK 21 or OpenJDK 25, depending on availability.
- Uses the official Jenkins LTS package repository.
- Verifies the Jenkins repository signing key.
- Enables and starts Jenkins automatically.
- Provides installation status and initial administrator password instructions.

## 2. Requirements

- An AWS EC2 instance running Ubuntu Linux.
- An internet connection.
- `sudo` privileges.
- A compatible Ubuntu APT repository with Java 21 or Java 25 available.
- `systemd` service management.

## 3. Supported Environment

The script is designed for multiple Ubuntu versions rather than a single fixed release.

| Environment | Status |
|---|---|
| Ubuntu 22.04 | Depends on package availability |
| Ubuntu 24.04 | Depends on package availability |
| Ubuntu 26.04 | Successfully tested |
| Other Ubuntu versions | Depends on compatibility |

**Tested environment:**
- OS: Ubuntu 26.04.1 LTS
- Architecture: AMD64
- Java: OpenJDK 21
- Jenkins: 2.580.3 LTS

Note: Compatibility depends on the availability of supported Java packages and the Jenkins package repository. Not every historical Ubuntu release is guaranteed to work.

## 4. Repository Structure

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

## 5. Jenkins Installation

### Step 1: Clone the repository

```bash
git clone https://github.com/tanveerrabbani5/DevOps-Tools-Setup.git
```

### Step 2: Navigate to the repository

```bash
cd DevOps-Tools-Setup
```

### Step 3: Run the installation script

Execute the following single command:

```bash
sudo ./Jenkins/LTS/install.sh
```

The script automatically performs the following tasks:

1. Detects the Ubuntu operating system.
2. Updates APT package information.
3. Installs required dependencies.
4. Checks Java 21 and Java 25 availability.
5. Installs the available supported Java version.
6. Downloads and verifies the official Jenkins signing key.
7. Configures the Jenkins LTS repository.
8. Installs Jenkins LTS.
9. Enables and starts the Jenkins service.

## 6. Verify Jenkins Installation

Check the Jenkins service:

```bash
sudo systemctl status jenkins
```

Check the Jenkins version:

```bash
dpkg -s jenkins | grep Version
```

Check the Java version:

```bash
java -version
```

Check whether Jenkins is listening on port 8080:

```bash
sudo ss -lntp | grep 8080
```

Expected service status:

```text
Active: active (running)
```

## 7. Configure AWS Security Group

To access Jenkins from your browser:

1. Open the AWS EC2 Console.
2. Select your EC2 instance.
3. Open its Security Group.
4. Edit the inbound rules.
5. Add the following rule:

| Setting | Value |
|---|---|
| Type | Custom TCP |
| Protocol | TCP |
| Port | 8080 |
| Source | Your public IP address (/32) |

**Security recommendation:** Do not expose port 8080 to the entire internet (`0.0.0.0/0`). Restrict access to your IP or use a secure access method.

## 8. Access Jenkins Dashboard

Open your browser:

```text
http://YOUR_EC2_PUBLIC_IP:8080
```

Replace `YOUR_EC2_PUBLIC_IP` with your EC2 instance's public IPv4 address.

### Unlock Jenkins

Retrieve the initial administrator password:

```bash
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
```

1. Copy the password.
2. Paste it into the Jenkins unlock page.
3. Select **Install suggested plugins**.
4. Create your administrator account.
5. Complete the setup.

Your Jenkins dashboard is now ready!

## 9. Jenkins Service Management

Start Jenkins:

```bash
sudo systemctl start jenkins
```

Stop Jenkins:

```bash
sudo systemctl stop jenkins
```

Restart Jenkins:

```bash
sudo systemctl restart jenkins
```

Check Jenkins status:

```bash
sudo systemctl status jenkins
```

Enable Jenkins at system startup:

```bash
sudo systemctl enable jenkins
```

View Jenkins logs:

```bash
sudo journalctl -u jenkins -f
```

## 10. Troubleshooting

### Jenkins service is not running

```bash
sudo systemctl status jenkins
```

Check detailed logs:

```bash
sudo journalctl -u jenkins -n 100 --no-pager
```

### Port 8080 is not accessible

Check:
- AWS Security Group inbound rules.
- EC2 instance public IP.
- Jenkins service status.
- Whether another application is using port 8080.

### Java installation issues

```bash
java -version
```

Check Java package availability through Ubuntu APT repositories.

### Jenkins initial password not found

```bash
sudo ls -l /var/lib/jenkins/secrets/
```

Check Jenkins service logs if the password file is missing.

## 11. Jenkins Documentation

Official Jenkins resources:

- [Jenkins Official Website](https://www.jenkins.io/)
- [Jenkins Linux Installation Guide](https://www.jenkins.io/doc/book/installing/linux/)
- [Jenkins Linux Upgrade Guide](https://www.jenkins.io/doc/book/upgrading/linux/)
- [Jenkins LTS Release Information](https://www.jenkins.io/download/lts/)
- [Jenkins Java Support Policy](https://www.jenkins.io/doc/book/platform-information/support-policy-java/)

## 12. Documentation Monitoring

The `monitoring/` directory contains a Python script that checks selected official Jenkins documentation pages.

The monitoring workflow can:
- Retrieve official Jenkins documentation.
- Compare the latest content with saved snapshots.
- Generate Markdown change reports.
- Run automatically through GitHub Actions.

See the monitoring script and `.github/workflows/jenkins-daily-check.yml` for implementation details.

---

**Project:** DevOps-Tools-Setup  
**Component:** Jenkins LTS  
**Installation method:** Automated Bash Script  
**Platform:** Ubuntu Linux / AWS EC2

---

## 👨‍💻Author

Hi, I'm Tanveer Rabbani A. I created this Jenkins installation script to simplify Jenkins setup across different Ubuntu versions.

**GitHub:** [tanveerrabbani5](https://github.com/tanveerrabbani5)