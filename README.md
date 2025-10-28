# SDN Infrastructure Setup

Minimal Python application for setting up Software-Defined Networking infrastructure on remote Debian servers.

## Features

- **OVS/OVN Setup** - Open vSwitch and Open Virtual Network
- **libvirt Integration** - KVM virtualization platform
- **Network Configuration** - Kernel parameters and modules
- **Remote Deployment** - SSH-based automation
- **Verification** - Comprehensive system checks

## Quick Start

### 1. Setup Dependencies

```bash
python3 setup.py
```

### 2. Deploy to Remote Server

```bash
python3 sdn_setup.py <host> -u <username> -p <password>
```

### Example

```bash
python3 sdn_setup.py 192.168.2.6 -u ramanuj -p "your_password"
```

## What It Sets Up

### Core Components
- **Open vSwitch 3.5.0** - Software-defined networking
- **OVN 25.03.0** - Network virtualization platform
- **libvirt/KVM** - Virtualization management
- **Kernel modules** - openvswitch, vhost_net, kvm

### Network Configuration
- IP forwarding enabled
- Connection tracking optimized
- Network buffer sizes tuned
- Required directories created

### Services Started
- `openvswitch-switch` - OVS daemon
- `libvirtd` - Virtualization daemon
- `ovn-controller` - OVN local controller
- OVN central databases (NB/SB)

## Ready For

- ✅ **Tenant networking** - Isolated network segments
- ✅ **VM creation** - libvirt-managed virtual machines
- ✅ **Network namespaces** - Container-style isolation
- 🔄 **ACL/Security Groups** - Future implementation
- 🔄 **BGP/FRR** - Future routing integration

## Files

- `sdn_setup.py` - Main application
- `setup.py` - Dependency installer
- `requirements.txt` - Python dependencies

## Requirements

- Python 3.6+
- SSH access to target server
- Debian 11/12/13 target system
- User with sudo privileges

## Architecture

```
┌─────────────────────────────────────────┐
│           Remote Debian Server          │
├─────────────────────────────────────────┤
│  ┌─────────────┐  ┌─────────────────┐   │
│  │    OVN      │  │   libvirt/KVM   │   │
│  │  Central    │  │                 │   │
│  │ ┌─────────┐ │  │ ┌─────────────┐ │   │
│  │ │   NB    │ │  │ │    VMs      │ │   │
│  │ │Database │ │  │ │             │ │   │
│  │ └─────────┘ │  │ └─────────────┘ │   │
│  │ ┌─────────┐ │  │                 │   │
│  │ │   SB    │ │  │                 │   │
│  │ │Database │ │  │                 │   │
│  │ └─────────┘ │  │                 │   │
│  └─────────────┘  └─────────────────┘   │
│  ┌─────────────────────────────────────┐ │
│  │        Open vSwitch (OVS)           │ │
│  │                                     │ │
│  │ ┌─────────────────────────────────┐ │ │
│  │ │           br-int                │ │ │
│  │ │      (Integration Bridge)       │ │ │
│  │ └─────────────────────────────────┘ │ │
│  └─────────────────────────────────────┘ │
└─────────────────────────────────────────┘
```

## Success Output

```
✅ SDN infrastructure setup completed!

Ready for:
- Tenant networking
- VM creation with libvirt  
- Network namespace isolation
- ACL and security groups (future)
```

## Troubleshooting

### Connection Issues
- Verify SSH service is running
- Check credentials and network connectivity
- Ensure user has sudo privileges

### Permission Issues
- User added to libvirt and openvswitch groups
- OVS commands run with sudo privileges
- Proper directory permissions set

### Service Issues
- All services auto-started and enabled
- Kernel modules loaded automatically
- Comprehensive verification performed

This application provides a solid foundation for building cloud-scale SDN infrastructure with tenant isolation, VM management, and network virtualization capabilities.