
# Kubernetes Cluster Setup Using Kubeadm

Automated installation of a Kubernetes cluster on Ubuntu EC2 instances using containerd, kubeadm, kubelet, kubectl, and Flannel CNI.

## Architecture

```text
                  Kubernetes Cluster
                          |
             +------------+------------+
             |                         |
       Control Plane                Worker Node
       Ubuntu EC2                   Ubuntu EC2
             |                         |
       Control-Plane/             Worker-Node/
         install.sh                 install.sh
             |                         |
             +------------+------------+
                          |
                    Common Scripts
                          |
             +------------+------------+
             |            |            |
        prerequisites  containerd  install-kubernetes
             |            |            |
             +------------+------------+
                          |
                     Flannel CNI
```

## Repository Structure

```text
Kubernetes/
├── Control-Plane/
│   └── install.sh
├── Worker-Node/
│   └── install.sh
├── Common/
│   ├── prerequisites.sh
│   ├── configure-containerd.sh
│   ├── install-kubernetes.sh
│   └── documentation-validator.sh
├── networking/
│   └── flannel.sh
├── Kubeadm/
│   └── install.sh
├── monitoring/
│   ├── check-kubernetes-docs.py
│   └── snapshots/
├── reports/
└── README.md
```

## Prerequisites

- Ubuntu EC2 instances.
- Minimum 2 CPU cores.
- Minimum 2 GB RAM.
- Internet connectivity.
- SSH access to both instances.
- Compatible security group rules between cluster nodes.

Recommended lab topology:

| Component | Instance |
|---|---|
| Control Plane | Ubuntu EC2 |
| Worker Node | Ubuntu EC2 |
| Container Runtime | containerd |
| Cluster Management | kubeadm |
| Networking | Flannel CNI |

## AWS Security Group Requirements

Configure communication between the control-plane and worker nodes.

| Port | Protocol | Purpose |
|---|---|---|
| 6443 | TCP | Kubernetes API server |
| 2379-2380 | TCP | etcd client and peer communication |
| 10250 | TCP | Kubelet API |
| 10257 | TCP | kube-controller-manager |
| 10259 | TCP | kube-scheduler |
| 8472 | UDP | Flannel VXLAN |

Restrict cluster communication to trusted cluster-node security groups. Do not expose these ports to the public internet.

For a single-control-plane lab, etcd and controller-manager ports should not be opened publicly.

## Installation

### 1. Clone the repository

Run on each EC2 instance:

```bash
git clone https://github.com/tanveerrabbani5/DevOps-Tools-Setup.git

cd DevOps-Tools-Setup
```

### 2. Install the Control Plane

On the control-plane EC2 instance:

```bash
sudo ./Kubernetes/Control-Plane/install.sh
```

The installer performs:

1. Documentation validation.
2. Ubuntu prerequisite configuration.
3. Swap disablement.
4. Kernel module configuration.
5. Containerd installation and configuration.
6. Kubernetes package installation.
7. Kubernetes control-plane initialization.
8. kubectl configuration.
9. Flannel CNI installation.
10. Node and system pod verification.
11. Worker join command generation.

The installer displays a temporary worker join command after successful installation.

### 3. Install the Worker Node

On the worker EC2 instance:

```bash
sudo ./Kubernetes/Worker-Node/install.sh
```

The installer performs:

1. Ubuntu prerequisite configuration.
2. Containerd installation and configuration.
3. Kubernetes package installation.
4. Kubernetes version compatibility check.
5. Secure worker join detail collection.
6. Kubernetes worker-node registration.
7. Kubelet verification.

Enter the control-plane version, endpoint, bootstrap token, and CA certificate hash when prompted.

Never commit the join token to GitHub.

### 4. Verify the Cluster

Run on the control-plane instance:

```bash
kubectl get nodes -o wide
```

Check all pods:

```bash
kubectl get pods -A
```

Check Flannel:

```bash
kubectl get pods -n kube-flannel
```

Check cluster information:

```bash
kubectl cluster-info
```

## Shared Scripts

| Script | Responsibility |
|---|---|
| prerequisites.sh | Ubuntu and kernel preparation |
| configure-containerd.sh | Container runtime configuration |
| install-kubernetes.sh | Kubernetes package installation |
| documentation-validator.sh | Documentation report and version validation |
| flannel.sh | Flannel CNI installation |

## Documentation Monitoring

The monitoring system checks official Kubernetes documentation and maintains snapshots and dated reports.

Run:

```bash
python3 Kubernetes/monitoring/check-kubernetes-docs.py
```

The installation scripts validate the generated documentation report before proceeding.

## Important Notes

- Use fresh Ubuntu instances for initial installation.
- Run the installer with sudo.
- Keep the control-plane and worker Kubernetes minor versions compatible.
- The control-plane installer is configured for a single-node lab and removes the control-plane scheduling taint.
- The worker node does not need the administrator kubeconfig.
- Protect the Kubernetes administrator configuration and bootstrap tokens.
- The generated worker token expires after 24 hours.
- The existing `Kubeadm/install.sh` is retained as a legacy installer; use the separate role-specific installers above.

## Official Documentation

- Kubernetes: https://kubernetes.io/docs/
- Kubeadm: https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/
- Containerd: https://containerd.io/docs/
- Flannel: https://github.com/flannel-io/flannel

## Author

Tanveer Rabbani

GitHub: https://github.com/tanveerrabbani5
