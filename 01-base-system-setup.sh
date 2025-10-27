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
    
    local debian_version=$(grep VERSION_ID /etc/os-release | cut -d'"' -f2 || echo "unknown")
    local debian_codename=$(grep VERSION_CODENAME /etc/os-release | cut -d'=' -f2 || echo "unknown")
    
    log "Detected Debian system: $(grep PRETTY_NAME /etc/os-release | cut -d'"' -f2)"
    log "Version: $debian_version, Codename: $debian_codename"
    
    # Warn about testing/unstable versions
    if [[ "$debian_codename" == "trixie" ]] || [[ "$debian_codename" == "sid" ]]; then
        warn "You are running Debian testing/unstable ($debian_codename)"
        warn "Some packages may have different names or may not be available"
        warn "This script will adapt to your system automatically"
    fi
}

update_system() {
    log "Updating system packages..."
    apt-get update -qq
    apt-get upgrade -y -qq
    
    # Install basic packages (software-properties-common may not exist in Debian testing/unstable)
    local basic_packages=(
        curl
        wget
        gnupg
        apt-transport-https
        ca-certificates
        lsb-release
    )
    
    # Try to install software-properties-common if available
    if apt-cache show software-properties-common >/dev/null 2>&1; then
        basic_packages+=(software-properties-common)
        log "Adding software-properties-common to installation"
    else
        warn "software-properties-common not available in this Debian version, skipping"
    fi
    
    apt-get install -y -qq "${basic_packages[@]}"
}

install_ovs_ovn() {
    log "Installing Open vSwitch and OVN packages..."
    
    # Define OVS/OVN packages
    local ovs_packages=(
        openvswitch-switch
        openvswitch-common
        python3-openvswitch
    )
    
    local ovn_packages=(
        ovn-central
        ovn-host
        ovn-common
    )
    
    # Check for python3-ovs package (may not exist in all versions)
    if apt-cache show python3-ovs >/dev/null 2>&1; then
        ovs_packages+=(python3-ovs)
        log "Adding python3-ovs to installation"
    else
        warn "python3-ovs not available, using python3-openvswitch only"
    fi
    
    # Install OVS packages
    log "Installing OVS packages: ${ovs_packages[*]}"
    apt-get install -y -qq "${ovs_packages[@]}"
    
    # Install OVN packages
    log "Installing OVN packages: ${ovn_packages[*]}"
    apt-get install -y -qq "${ovn_packages[@]}"
    
    # Enable and start OVS service
    systemctl enable openvswitch-switch
    systemctl start openvswitch-switch
    
    # Wait for OVS to start
    sleep 2
    
    log "OVS version: $(ovs-vsctl --version | head -1)"
    log "OVN version: $(ovn-nbctl --version | head -1)"
}

install_libvirt() {
    log "Installing libvirt and virtualization tools..."
    
    local libvirt_packages=(
        qemu-kvm
        libvirt-daemon-system
        libvirt-clients
        bridge-utils
        python3-libvirt
    )
    
    # Optional packages that may not be available in all versions
    local optional_packages=(
        virtinst
        virt-manager
    )
    
    # Install core libvirt packages
    apt-get install -y -qq "${libvirt_packages[@]}"
    
    # Try to install optional packages
    for pkg in "${optional_packages[@]}"; do
        if apt-cache show "$pkg" >/dev/null 2>&1; then
            log "Installing optional package: $pkg"
            apt-get install -y -qq "$pkg"
        else
            warn "Optional package $pkg not available, skipping"
        fi
    done
    
    # Enable and start libvirt
    systemctl enable libvirtd
    systemctl start libvirtd
    
    # Wait for libvirt to start
    sleep 2
    
    # Add current user to libvirt group if not root
    if [[ -n "${SUDO_USER:-}" ]]; then
        usermod -aG libvirt "$SUDO_USER"
        log "Added $SUDO_USER to libvirt group"
    fi
}

install_networking_tools() {
    log "Installing networking and debugging tools..."
    
    # Core networking tools (should be available in all Debian versions)
    local core_tools=(
        iproute2
        iputils-ping
        tcpdump
        nftables
        iptables
        ethtool
        python3-pip
        jq
    )
    
    # Optional tools that may have different names or availability
    local optional_tools=(
        traceroute
        netcat-openbsd
        net-tools
        dnsutils
        python3-yaml
    )
    
    # Install core tools
    log "Installing core networking tools..."
    apt-get install -y -qq "${core_tools[@]}"
    
    # Install optional tools with fallbacks
    for tool in "${optional_tools[@]}"; do
        if apt-cache show "$tool" >/dev/null 2>&1; then
            log "Installing $tool"
            apt-get install -y -qq "$tool"
        else
            case "$tool" in
                "netcat-openbsd")
                    if apt-cache show netcat >/dev/null 2>&1; then
                        log "Installing netcat (fallback for netcat-openbsd)"
                        apt-get install -y -qq netcat
                    else
                        warn "No netcat package available"
                    fi
                    ;;
                "traceroute")
                    if apt-cache show inetutils-traceroute >/dev/null 2>&1; then
                        log "Installing inetutils-traceroute (fallback for traceroute)"
                        apt-get install -y -qq inetutils-traceroute
                    else
                        warn "No traceroute package available"
                    fi
                    ;;
                *)
                    warn "Optional tool $tool not available, skipping"
                    ;;
            esac
        fi
    done
    
    # Install Python networking libraries
    log "Installing Python networking libraries..."
    pip3 install --quiet --break-system-packages netaddr ipaddress 2>/dev/null || \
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
EOF
    
    # Apply sysctl settings (suppress bridge warnings if bridge module not loaded)
    sysctl -p /etc/sysctl.d/99-ovs-ovn.conf 2>/dev/null || true
    
    # Apply bridge settings separately after bridge module is loaded
    cat > /etc/sysctl.d/99-ovs-ovn-bridge.conf << EOF
# Bridge netfilter settings (applied after bridge module loads)
net.bridge.bridge-nf-call-iptables = 0
net.bridge.bridge-nf-call-ip6tables = 0
net.bridge.bridge-nf-call-arptables = 0
EOF
    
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