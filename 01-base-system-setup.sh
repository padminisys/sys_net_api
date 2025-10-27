#!/bin/bash
#
# OVS/OVN Base System Setup Script
# Installs and configures OVS, OVN, and dependencies on Debian
# Run as root on a fresh Debian system
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log() {
    echo -e "${GREEN}[$(date +'%Y-%m-%d %H:%M:%S')] $1${NC}"
}

warn() {
    echo -e "${YELLOW}[$(date +'%Y-%m-%d %H:%M:%S')] WARNING: $1${NC}"
}

error() {
    echo -e "${RED}[$(date +'%Y-%m-%d %H:%M:%S')] ERROR: $1${NC}"
    exit 1
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root"
    fi
}

check_debian() {
    if ! grep -q "Debian" /etc/os-release; then
        error "This script is designed for Debian systems"
    fi
    log "Detected Debian system: $(grep PRETTY_NAME /etc/os-release | cut -d'"' -f2)"
}

update_system() {
    log "Updating system packages..."
    apt-get update -qq
    apt-get upgrade -y -qq
    apt-get install -y -qq \
        curl \
        wget \
        gnupg \
        software-properties-common \
        apt-transport-https \
        ca-certificates \
        lsb-release
}

install_ovs_ovn() {
    log "Installing Open vSwitch and OVN packages..."
    
    # Install OVS and OVN from Debian repositories
    apt-get install -y -qq \
        openvswitch-switch \
        openvswitch-common \
        ovn-central \
        ovn-host \
        ovn-common \
        python3-openvswitch \
        python3-ovs
    
    # Enable and start OVS service
    systemctl enable openvswitch-switch
    systemctl start openvswitch-switch
    
    log "OVS version: $(ovs-vsctl --version | head -1)"
    log "OVN version: $(ovn-nbctl --version | head -1)"
}

install_libvirt() {
    log "Installing libvirt and virtualization tools..."
    
    apt-get install -y -qq \
        qemu-kvm \
        libvirt-daemon-system \
        libvirt-clients \
        virtinst \
        virt-manager \
        bridge-utils \
        python3-libvirt
    
    # Enable and start libvirt
    systemctl enable libvirtd
    systemctl start libvirtd
    
    # Add current user to libvirt group if not root
    if [[ -n "${SUDO_USER:-}" ]]; then
        usermod -aG libvirt "$SUDO_USER"
        log "Added $SUDO_USER to libvirt group"
    fi
}

install_networking_tools() {
    log "Installing networking and debugging tools..."
    
    apt-get install -y -qq \
        iproute2 \
        iputils-ping \
        traceroute \
        tcpdump \
        netcat-openbsd \
        nftables \
        iptables \
        ethtool \
        net-tools \
        dnsutils \
        jq \
        python3-pip \
        python3-yaml
    
    # Install Python networking libraries
    pip3 install --quiet netaddr ipaddress
}

configure_kernel_modules() {
    log "Configuring kernel modules for networking..."
    
    # Load required kernel modules
    modprobe openvswitch
    modprobe vhost_net
    modprobe kvm
    
    # Make modules persistent
    cat > /etc/modules-load.d/ovs-ovn.conf << EOF
# OVS/OVN required modules
openvswitch
vhost_net
kvm
EOF
    
    log "Kernel modules configured"
}

configure_sysctl() {
    log "Configuring kernel parameters for networking..."
    
    cat > /etc/sysctl.d/99-ovs-ovn.conf << EOF
# Network performance and security settings for OVS/OVN

# Enable IP forwarding
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1

# Increase connection tracking table sizes
net.netfilter.nf_conntrack_max = 1048576
net.netfilter.nf_conntrack_tcp_timeout_established = 7200

# Optimize network buffer sizes
net.core.rmem_default = 262144
net.core.rmem_max = 16777216
net.core.wmem_default = 262144
net.core.wmem_max = 16777216

# Increase maximum number of open files
fs.file-max = 1048576

# Bridge netfilter settings
net.bridge.bridge-nf-call-iptables = 0
net.bridge.bridge-nf-call-ip6tables = 0
net.bridge.bridge-nf-call-arptables = 0
EOF
    
    # Apply sysctl settings
    sysctl -p /etc/sysctl.d/99-ovs-ovn.conf
    log "Kernel parameters configured"
}

create_directories() {
    log "Creating required directories..."
    
    mkdir -p /etc/ovn
    mkdir -p /var/log/ovn
    mkdir -p /var/lib/ovn
    mkdir -p /opt/ovn-scripts
    
    # Set proper permissions
    chown -R ovn:ovn /var/log/ovn /var/lib/ovn /etc/ovn
    chmod 755 /opt/ovn-scripts
}

verify_installation() {
    log "Verifying installation..."
    
    # Check OVS
    if ! ovs-vsctl show >/dev/null 2>&1; then
        error "OVS is not running properly"
    fi
    
    # Check libvirt
    if ! virsh version >/dev/null 2>&1; then
        error "libvirt is not running properly"
    fi
    
    # Check kernel modules
    if ! lsmod | grep -q openvswitch; then
        error "openvswitch kernel module not loaded"
    fi
    
    log "All components verified successfully"
}

display_status() {
    log "Installation completed successfully!"
    echo
    echo -e "${BLUE}=== System Status ===${NC}"
    echo "OVS Status: $(systemctl is-active openvswitch-switch)"
    echo "libvirt Status: $(systemctl is-active libvirtd)"
    echo "OVS Version: $(ovs-vsctl --version | head -1 | awk '{print $4}')"
    echo "OVN Version: $(ovn-nbctl --version | head -1 | awk '{print $4}')"
    echo
    echo -e "${BLUE}=== Next Steps ===${NC}"
    echo "1. Run 02-ovn-central-setup.sh to configure OVN central services"
    echo "2. Run 03-tenant-network-setup.sh to create tenant networks"
    echo "3. Reboot recommended to ensure all kernel modules are properly loaded"
}

main() {
    log "Starting OVS/OVN base system setup..."
    
    check_root
    check_debian
    update_system
    configure_kernel_modules
    configure_sysctl
    install_ovs_ovn
    install_libvirt
    install_networking_tools
    create_directories
    verify_installation
    display_status
    
    log "Base system setup completed successfully!"
}

# Execute main function
main "$@"