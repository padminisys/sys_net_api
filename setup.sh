#!/bin/bash
#
# Quick Setup Script for OVN Tenant Networks
# Automated deployment of complete SDN solution
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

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

info() {
    echo -e "${BLUE}[$(date +'%Y-%m-%d %H:%M:%S')] INFO: $1${NC}"
}

usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Quick setup script for OVN tenant networks.

OPTIONS:
    --full-install          Complete installation (base + central + tenant)
    --base-only            Install base system only
    --central-only         Setup OVN central only
    --tenant-only          Create default tenant only
    --with-demo            Create demo environment with test VMs/namespaces
    --validate             Run validation tests after setup
    --skip-reboot-check    Skip reboot recommendation
    -h, --help             Show this help message

EXAMPLES:
    # Complete installation with demo
    $0 --full-install --with-demo --validate

    # Base installation only
    $0 --base-only

    # Setup central and create tenant
    $0 --central-only --tenant-only

EOF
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

make_scripts_executable() {
    log "Making scripts executable..."
    chmod +x ./*.sh
}

display_banner() {
    echo -e "${CYAN}"
    cat << 'EOF'
╔═══════════════════════════════════════════════════════════════╗
║                                                               ║
║    OVN Tenant Network Setup - Complete SDN Solution          ║
║                                                               ║
║    • Multi-tenant network isolation with OVN                 ║
║    • VM integration with libvirt                             ║
║    • Network namespace support                               ║
║    • Comprehensive testing and validation                    ║
║                                                               ║
╚═══════════════════════════════════════════════════════════════╝
EOF
    echo -e "${NC}"
}

run_base_setup() {
    log "Running base system setup..."
    if ./01-base-system-setup.sh; then
        log "Base system setup completed successfully"
    else
        error "Base system setup failed"
    fi
}

run_central_setup() {
    log "Running OVN central setup..."
    if ./02-ovn-central-setup.sh; then
        log "OVN central setup completed successfully"
    else
        error "OVN central setup failed"
    fi
}

create_default_tenant() {
    log "Creating default tenant network..."
    if ./03-tenant-network-setup.sh; then
        log "Default tenant network created successfully"
    else
        error "Default tenant creation failed"
    fi
}

create_demo_environment() {
    log "Creating demo environment..."
    
    # Create additional tenant for isolation testing
    info "Creating production tenant..."
    ./03-tenant-network-setup.sh -t production -s 10.200.1.0/24 || warn "Production tenant creation failed"
    
    # Create demo namespaces
    info "Creating demo network namespaces..."
    ./05-namespace-isolation.sh -n web-ns -t tenant1 || warn "Web namespace creation failed"
    ./05-namespace-isolation.sh -n app-ns -t tenant1 || warn "App namespace creation failed"
    ./05-namespace-isolation.sh -n db-ns -t production || warn "DB namespace creation failed"
    
    log "Demo environment created"
    
    # Display demo info
    echo
    echo -e "${BLUE}=== Demo Environment Created ===${NC}"
    echo "Tenants:"
    echo "  • tenant1 (10.100.1.0/24) - Default tenant with web-ns, app-ns"
    echo "  • production (10.200.1.0/24) - Production tenant with db-ns"
    echo
    echo "Test connectivity:"
    echo "  • Same tenant: ip netns exec web-ns ping \$(source /opt/ovn-scripts/netns/app-ns.info && echo \$IP_ADDRESS)"
    echo "  • Cross tenant: ip netns exec web-ns ping \$(source /opt/ovn-scripts/netns/db-ns.info && echo \$IP_ADDRESS) # Should fail"
    echo
}

run_validation() {
    log "Running validation tests..."
    if ./06-validation-testing.sh --full-suite; then
        log "All validation tests passed!"
    else
        warn "Some validation tests failed. Check the output above."
    fi
}

display_completion_summary() {
    echo
    echo -e "${CYAN}╔═══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}║                    Setup Complete!                           ║${NC}"
    echo -e "${CYAN}╚═══════════════════════════════════════════════════════════════╝${NC}"
    echo
    echo -e "${BLUE}=== System Status ===${NC}"
    echo "OVS Status: $(systemctl is-active openvswitch-switch 2>/dev/null || echo 'inactive')"
    echo "OVN Central: $(systemctl is-active ovn-central 2>/dev/null || echo 'inactive')"
    echo "OVN Controller: $(systemctl is-active ovn-controller 2>/dev/null || echo 'inactive')"
    echo
    echo -e "${BLUE}=== Available Commands ===${NC}"
    echo "List tenants:     ./03-tenant-network-setup.sh --list"
    echo "List namespaces:  ./05-namespace-isolation.sh --list"
    echo "List VMs:         ./04-vm-integration.sh --list"
    echo "Run tests:        ./06-validation-testing.sh --full-suite"
    echo
    echo -e "${BLUE}=== Quick Examples ===${NC}"
    echo "Create tenant:    ./03-tenant-network-setup.sh -t myapp -s 10.150.1.0/24"
    echo "Create namespace: ./05-namespace-isolation.sh -n myapp-ns -t myapp"
    echo "Create VM:        ./04-vm-integration.sh -n myvm -t myapp -i /path/to/iso"
    echo
    echo -e "${BLUE}=== Documentation ===${NC}"
    echo "Full documentation: README.md"
    echo "Architecture guide: See README.md - Architecture Overview"
    echo "Troubleshooting:    See README.md - Troubleshooting section"
    echo
    
    if [[ "$SKIP_REBOOT_CHECK" != "true" ]]; then
        echo -e "${YELLOW}=== Recommendation ===${NC}"
        echo "A system reboot is recommended to ensure all kernel modules"
        echo "and services are properly loaded and configured."
        echo
        echo "Reboot now? (y/N): "
        read -r response
        if [[ "$response" =~ ^[Yy]$ ]]; then
            log "Rebooting system..."
            reboot
        fi
    fi
}

# Parse command line arguments
FULL_INSTALL=false
BASE_ONLY=false
CENTRAL_ONLY=false
TENANT_ONLY=false
WITH_DEMO=false
VALIDATE=false
SKIP_REBOOT_CHECK=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --full-install)
            FULL_INSTALL=true
            shift
            ;;
        --base-only)
            BASE_ONLY=true
            shift
            ;;
        --central-only)
            CENTRAL_ONLY=true
            shift
            ;;
        --tenant-only)
            TENANT_ONLY=true
            shift
            ;;
        --with-demo)
            WITH_DEMO=true
            shift
            ;;
        --validate)
            VALIDATE=true
            shift
            ;;
        --skip-reboot-check)
            SKIP_REBOOT_CHECK=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            error "Unknown option: $1"
            ;;
    esac
done

# Default to full install if no specific options
if [[ "$FULL_INSTALL" == "false" && "$BASE_ONLY" == "false" && "$CENTRAL_ONLY" == "false" && "$TENANT_ONLY" == "false" ]]; then
    FULL_INSTALL=true
fi

main() {
    display_banner
    check_root
    check_debian
    make_scripts_executable
    
    # Execute based on options
    if [[ "$FULL_INSTALL" == "true" || "$BASE_ONLY" == "true" ]]; then
        run_base_setup
    fi
    
    if [[ "$FULL_INSTALL" == "true" || "$CENTRAL_ONLY" == "true" ]]; then
        run_central_setup
    fi
    
    if [[ "$FULL_INSTALL" == "true" || "$TENANT_ONLY" == "true" ]]; then
        create_default_tenant
    fi
    
    if [[ "$WITH_DEMO" == "true" ]]; then
        create_demo_environment
    fi
    
    if [[ "$VALIDATE" == "true" ]]; then
        run_validation
    fi
    
    display_completion_summary
}

# Execute main function
main "$@"