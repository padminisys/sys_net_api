# OVN Tenant Network Setup - Complete SDN Solution

A comprehensive Software-Defined Networking (SDN) solution for creating secure, isolated tenant networks using **Open vSwitch (OVS)**, **Open Virtual Network (OVN)**, and **libvirt** on Debian GNU/Linux.

## 🏗️ Architecture Overview

This solution provides:
- **Multi-tenant network isolation** using OVN logical switches and routers
- **VM integration** with libvirt for automated provisioning
- **Network namespace isolation** for containerized workloads
- **Scalable foundation** for ACLs, NAT, Load Balancing, and Security Groups
- **Complete automation** from bare metal to running workloads

### Network Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                        Physical Host                            │
├─────────────────────────────────────────────────────────────────┤
│  ┌─────────────┐  ┌─────────────┐  ┌─────────────────────────┐  │
│  │   Tenant A  │  │   Tenant B  │  │      Management         │  │
│  │             │  │             │  │                         │  │
│  │ ┌─────────┐ │  │ ┌─────────┐ │  │ ┌─────────┐ ┌─────────┐ │  │
│  │ │   VM1   │ │  │ │   VM3   │ │  │ │ OVN-NB  │ │ OVN-SB  │ │  │
│  │ │10.100.1.│ │  │ │10.100.2.│ │  │ │Database │ │Database │ │  │
│  │ │   .10   │ │  │ │   .10   │ │  │ └─────────┘ └─────────┘ │  │
│  │ └─────────┘ │  │ └─────────┘ │  │                         │  │
│  │             │  │             │  │ ┌─────────────────────┐ │  │
│  │ ┌─────────┐ │  │ ┌─────────┐ │  │ │    ovn-northd       │ │  │
│  │ │   VM2   │ │  │ │  NetNS  │ │  │ │  (Control Plane)    │ │  │
│  │ │10.100.1.│ │  │ │10.100.2.│ │  │ └─────────────────────┘ │  │
│  │ │   .20   │ │  │ │   .30   │ │  │                         │  │
│  │ └─────────┘ │  │ └─────────┘ │  └─────────────────────────┘  │
│  └─────────────┘  └─────────────┘                               │
│           │                │                                    │
│  ┌─────────────────────────────────────────────────────────────┤
│  │              OVN Logical Layer                              │
│  │                                                             │
│  │ ┌─────────────┐  ┌─────────────┐                           │
│  │ │tenant-a-    │  │tenant-b-    │                           │
│  │ │  switch     │  │  switch     │                           │
│  │ └──────┬──────┘  └──────┬──────┘                           │
│  │        │                │                                  │
│  │ ┌──────┴──────┐  ┌──────┴──────┐                           │
│  │ │tenant-a-    │  │tenant-b-    │                           │
│  │ │  router     │  │  router     │                           │
│  │ └─────────────┘  └─────────────┘                           │
│  └─────────────────────────────────────────────────────────────┤
│  │              OVS Data Plane                                 │
│  │                                                             │
│  │ ┌─────────────────────────────────────────────────────────┐ │
│  │ │                   br-int                                │ │
│  │ │            (Integration Bridge)                         │ │
│  │ └─────────────────────────────────────────────────────────┘ │
│  └─────────────────────────────────────────────────────────────┤
│                        Physical NICs                           │
└─────────────────────────────────────────────────────────────────┘
```

## 📋 Prerequisites

- **Debian 11/12** (fresh installation recommended)
- **Root access** or sudo privileges
- **Minimum 4GB RAM** and 20GB disk space
- **SSH access** to the target machine
- **Internet connectivity** for package installation

## 🚀 Quick Start

### Step 1: Base System Setup

Run the base system setup script to install and configure all required components:

```bash
# Make scripts executable
chmod +x *.sh

# Install OVS, OVN, libvirt, and dependencies
sudo ./01-base-system-setup.sh
```

This script will:
- Install Open vSwitch and OVN packages
- Configure libvirt and KVM
- Install networking tools and Python libraries
- Configure kernel modules and sysctl parameters
- Create required directories and users

### Step 2: OVN Central Controller Setup

Configure the OVN central control plane:

```bash
# Setup OVN Northbound/Southbound databases and northd daemon
sudo ./02-ovn-central-setup.sh
```

This script will:
- Initialize OVN Northbound and Southbound databases
- Start OVN database servers
- Configure and start ovn-northd daemon
- Setup OVN controller on local host
- Create systemd services for automatic startup

### Step 3: Create Tenant Networks

Create isolated tenant networks:

```bash
# Create default tenant network
sudo ./03-tenant-network-setup.sh

# Create custom tenant network
sudo ./03-tenant-network-setup.sh -t production -s 10.200.1.0/24 -g 10.200.1.1

# List existing tenants
sudo ./03-tenant-network-setup.sh --list
```

### Step 4: Deploy VMs (Optional)

Create VMs connected to tenant networks:

```bash
# Create VM with installation ISO
sudo ./04-vm-integration.sh -n web-server -t tenant1 -i /path/to/debian.iso -m 2048 -c 2

# List VMs and their network connections
sudo ./04-vm-integration.sh --list

# Start/stop VMs
sudo ./04-vm-integration.sh --start web-server
sudo ./04-vm-integration.sh --stop web-server
```

### Step 5: Create Network Namespaces (Optional)

Create isolated network namespaces for containerized workloads:

```bash
# Create namespace in tenant network
sudo ./05-namespace-isolation.sh -n app-ns -t tenant1

# Execute commands in namespace
sudo ./05-namespace-isolation.sh --exec app-ns "ip addr show"

# Open shell in namespace
sudo ./05-namespace-isolation.sh --shell app-ns
```

### Step 6: Validate Setup

Run comprehensive tests to validate the installation:

```bash
# Run full test suite
sudo ./06-validation-testing.sh --full-suite

# Run specific test categories
sudo ./06-validation-testing.sh --basic-tests
sudo ./06-validation-testing.sh --isolation-tests
```

## 📚 Detailed Usage Guide

### Script Reference

#### [`01-base-system-setup.sh`](01-base-system-setup.sh)
**Purpose**: Install and configure base system components

**Key Features**:
- Installs OVS/OVN from Debian repositories
- Configures libvirt and KVM virtualization
- Sets up networking tools and Python libraries
- Optimizes kernel parameters for networking performance
- Creates required directories and sets permissions

**Usage**:
```bash
sudo ./01-base-system-setup.sh
```

#### [`02-ovn-central-setup.sh`](02-ovn-central-setup.sh)
**Purpose**: Configure OVN central control plane

**Key Features**:
- Initializes OVN Northbound and Southbound databases
- Starts OVN database servers with proper configuration
- Configures ovn-northd daemon for logical-to-physical translation
- Sets up OVN controller for local host integration
- Creates systemd services for automatic startup

**Usage**:
```bash
sudo ./02-ovn-central-setup.sh
```

**Verification**:
```bash
# Check OVN services
systemctl status ovn-central
ovn-nbctl show
ovn-sbctl show
```

#### [`03-tenant-network-setup.sh`](03-tenant-network-setup.sh)
**Purpose**: Create and manage isolated tenant networks

**Key Features**:
- Creates OVN logical switches and routers per tenant
- Configures DHCP services for automatic IP assignment
- Implements tenant isolation at the logical network level
- Supports custom subnets and IP ranges
- Provides tenant network lifecycle management

**Usage Examples**:
```bash
# Create default tenant
sudo ./03-tenant-network-setup.sh

# Create custom tenant
sudo ./03-tenant-network-setup.sh -t production -s 10.200.1.0/24 -g 10.200.1.1

# List all tenants
sudo ./03-tenant-network-setup.sh --list

# Remove tenant
sudo ./03-tenant-network-setup.sh --remove tenant1
```

**Network Components Created**:
- Logical Switch: `{tenant}-switch`
- Logical Router: `{tenant}-router`
- Router Port: `{tenant}-router-port`
- Switch Port: `{tenant}-switch-port`
- DHCP Options for automatic IP assignment

#### [`04-vm-integration.sh`](04-vm-integration.sh)
**Purpose**: Create and manage VMs connected to tenant networks

**Key Features**:
- Automated VM creation with libvirt integration
- Automatic IP assignment from tenant subnet
- OVN logical switch port creation and binding
- VM lifecycle management (start, stop, remove)
- VNC console access configuration

**Usage Examples**:
```bash
# Create VM with ISO
sudo ./04-vm-integration.sh -n web-server -t production -i /path/to/debian.iso -m 2048 -c 2

# List all VMs
sudo ./04-vm-integration.sh --list

# Start VM
sudo ./04-vm-integration.sh --start web-server

# Remove VM
sudo ./04-vm-integration.sh --remove web-server

# Create only OVN port (for manual VM creation)
sudo ./04-vm-integration.sh --create-port-only -n my-port -t tenant1
```

**VM Configuration**:
- Automatic MAC address generation
- IP assignment from tenant DHCP pool
- OVS bridge integration
- VNC console on localhost
- Virtio drivers for performance

#### [`05-namespace-isolation.sh`](05-namespace-isolation.sh)
**Purpose**: Create network namespaces connected to tenant networks

**Key Features**:
- Creates isolated network namespaces
- Connects namespaces to OVN logical switches via veth pairs
- Automatic IP assignment and network configuration
- Container-ready namespace configuration
- Namespace lifecycle management

**Usage Examples**:
```bash
# Create namespace
sudo ./05-namespace-isolation.sh -n app-ns -t tenant1

# Create with static IP
sudo ./05-namespace-isolation.sh -n db-ns -t production -i 10.200.1.50

# Execute command in namespace
sudo ./05-namespace-isolation.sh --exec app-ns "ip addr show"

# Open shell in namespace
sudo ./05-namespace-isolation.sh --shell app-ns

# Create container-ready namespace
sudo ./05-namespace-isolation.sh --create-container container-ns -t tenant1

# List namespaces
sudo ./05-namespace-isolation.sh --list
```

**Network Configuration**:
- Veth pair creation (host-side and namespace-side)
- OVS bridge integration
- Default route configuration
- Loopback interface setup

#### [`06-validation-testing.sh`](06-validation-testing.sh)
**Purpose**: Comprehensive testing and validation suite

**Key Features**:
- OVN/OVS functionality testing
- Tenant network connectivity validation
- Cross-tenant isolation verification
- Performance and latency testing
- Security feature validation

**Usage Examples**:
```bash
# Run full test suite
sudo ./06-validation-testing.sh --full-suite

# Run specific tests
sudo ./06-validation-testing.sh --basic-tests
sudo ./06-validation-testing.sh --isolation-tests
sudo ./06-validation-testing.sh --performance-tests
sudo ./06-validation-testing.sh --security-tests

# Create test environment
sudo ./06-validation-testing.sh --create-test-env

# Clean up test resources
sudo ./06-validation-testing.sh --cleanup-tests
```

## 🔧 Advanced Configuration

### Custom Network Topologies

#### Multi-Subnet Tenants
```bash
# Create tenant with multiple subnets
sudo ./03-tenant-network-setup.sh -t multi-tier -s 10.100.0.0/16

# Create web tier subnet
sudo ./05-namespace-isolation.sh -n web-ns -t multi-tier -i 10.100.1.10

# Create app tier subnet  
sudo ./05-namespace-isolation.sh -n app-ns -t multi-tier -i 10.100.2.10

# Create db tier subnet
sudo ./05-namespace-isolation.sh -n db-ns -t multi-tier -i 10.100.3.10
```

#### High-Availability Setup
```bash
# Configure multiple OVN central nodes (on each node)
sudo ./02-ovn-central-setup.sh

# Configure OVN controller to connect to HA cluster
ovs-vsctl set open_vswitch . external_ids:ovn-remote="tcp:node1:6642,tcp:node2:6642,tcp:node3:6642"
```

### Performance Tuning

#### Kernel Parameters
```bash
# Optimize for high-performance networking
echo 'net.core.rmem_max = 134217728' >> /etc/sysctl.d/99-ovn-performance.conf
echo 'net.core.wmem_max = 134217728' >> /etc/sysctl.d/99-ovn-performance.conf
echo 'net.ipv4.tcp_rmem = 4096 87380 134217728' >> /etc/sysctl.d/99-ovn-performance.conf
echo 'net.ipv4.tcp_wmem = 4096 65536 134217728' >> /etc/sysctl.d/99-ovn-performance.conf
sysctl -p /etc/sysctl.d/99-ovn-performance.conf
```

#### OVS Performance
```bash
# Enable multi-queue for better performance
ovs-vsctl set Open_vSwitch . other_config:n-handler-threads=4
ovs-vsctl set Open_vSwitch . other_config:n-revalidator-threads=4
```

### Security Hardening

#### Enable TLS for OVN Databases
```bash
# Generate certificates (example with self-signed)
ovs-pki init
ovs-pki req+sign ovn-central
ovs-pki req+sign ovn-controller

# Configure TLS for NB database
ovn-nbctl set-ssl /etc/ovn/ovn-central-privkey.pem /etc/ovn/ovn-central-cert.pem /etc/ovn/cacert.pem
```

#### Firewall Configuration
```bash
# Allow OVN database ports
ufw allow 6641/tcp  # OVN Northbound
ufw allow 6642/tcp  # OVN Southbound

# Allow Geneve tunnel traffic
ufw allow 6081/udp  # Geneve
```

## 🔍 Troubleshooting

### Common Issues and Solutions

#### OVN Database Connection Issues
```bash
# Check database status
systemctl status ovn-nb-ovsdb ovn-sb-ovsdb

# Check database connectivity
ovn-nbctl --timeout=10 show
ovn-sbctl --timeout=10 show

# Check logs
journalctl -u ovn-nb-ovsdb -f
journalctl -u ovn-sb-ovsdb -f
```

#### Network Connectivity Issues
```bash
# Check OVS bridge status
ovs-vsctl show

# Check OVN logical topology
ovn-nbctl show

# Check physical bindings
ovn-sbctl show

# Trace packet flow
ovn-trace tenant1-switch 'inport=="vm1-port" && eth.src==52:54:00:xx:xx:xx && ip4.src==10.100.1.10 && ip4.dst==10.100.1.20'
```

#### VM/Namespace Connectivity Issues
```bash
# Check interface status in namespace
ip netns exec test-ns ip addr show
ip netns exec test-ns ip route show

# Check OVN port status
ovn-nbctl lsp-get-addresses vm1-port
ovn-nbctl lsp-get-port-security vm1-port

# Check OVS port status
ovs-vsctl show | grep -A5 vm1-ovs
```

### Log Locations

- **OVN Northbound DB**: `/var/log/ovn/ovnnb_db.log`
- **OVN Southbound DB**: `/var/log/ovn/ovnsb_db.log`
- **OVN northd**: `/var/log/ovn/ovn-northd.log`
- **OVN controller**: `/var/log/ovn/ovn-controller.log`
- **OVS**: `/var/log/openvswitch/`
- **libvirt**: `/var/log/libvirt/`

### Diagnostic Commands

```bash
# OVN status
ovn-nbctl show
ovn-sbctl show
ovn-sbctl lflow-list

# OVS status
ovs-vsctl show
ovs-ofctl dump-flows br-int

# Network namespace debugging
ip netns list
ip netns exec <namespace> ip addr show
ip netns exec <namespace> ip route show

# VM debugging
virsh list --all
virsh domiflist <vm-name>
virsh console <vm-name>
```

## 🔮 Future Enhancements

This foundation supports adding:

### Security Features
- **Access Control Lists (ACLs)** for fine-grained traffic control
- **Security Groups** for VM-level firewall rules
- **Network Address Translation (NAT)** for external connectivity
- **VPN integration** for secure remote access

### Load Balancing
- **OVN native load balancers** for L4 load balancing
- **HAProxy integration** for L7 load balancing
- **Health checks** and automatic failover

### Advanced Networking
- **BGP integration** with FRR for external routing
- **VLAN tagging** for physical network integration
- **QoS policies** for bandwidth management
- **Network monitoring** and telemetry

### Orchestration Integration
- **Kubernetes CNI plugin** development
- **OpenStack integration** for cloud platforms
- **Docker network driver** for container orchestration
- **Terraform provider** for infrastructure as code

## 📖 References

- [OVN Architecture Guide](http://docs.openvswitch.org/en/latest/topics/integration/)
- [Open vSwitch Documentation](http://docs.openvswitch.org/)
- [libvirt Networking](https://libvirt.org/formatnetwork.html)
- [Debian Networking Guide](https://wiki.debian.org/NetworkConfiguration)

## 🤝 Contributing

This is a production-ready foundation for SDN tenant networks. Contributions for additional features, performance improvements, and bug fixes are welcome.

## 📄 License

This project is provided as-is for educational and production use. Please review and test thoroughly before deploying in production environments.

---

**Implementation Summary**

This complete SDN solution provides:
- ✅ **Automated installation** and configuration on Debian
- ✅ **Multi-tenant isolation** with OVN logical networks  
- ✅ **VM integration** with libvirt and automatic provisioning
- ✅ **Network namespace support** for containerized workloads
- ✅ **Comprehensive testing** and validation suite
- ✅ **Production-ready** systemd services and logging
- ✅ **Scalable architecture** for future enhancements

The scripts are designed to be **idempotent**, **well-documented**, and **production-ready** for deployment in enterprise environments.