#!/bin/bash
#
# OVN Tenant Network Setup Script
# Creates isolated tenant networks with logical switches and routers
# Provides foundation for secure multi-tenant workloads
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Default configuration
DEFAULT_TENANT_NAME="tenant1"
DEFAULT_TENANT_SUBNET="10.100.1.0/24"
DEFAULT_GATEWAY_IP="10.100.1.1"
DEFAULT_DHCP_START="10.100.1.10"
DEFAULT_DHCP_END="10.100.1.200"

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

usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Create an isolated OVN tenant network with logical switch and router.

OPTIONS:
    -t, --tenant NAME       Tenant name (default: $DEFAULT_TENANT_NAME)
    -s, --subnet CIDR       Tenant subnet CIDR (default: $DEFAULT_TENANT_SUBNET)
    -g, --gateway IP        Gateway IP address (default: $DEFAULT_GATEWAY_IP)
    -d, --dhcp-range START-END  DHCP range (default: $DEFAULT_DHCP_START-$DEFAULT_DHCP_END)
    -l, --list              List existing tenants
    -r, --remove NAME       Remove tenant network
    -h, --help              Show this help message

EXAMPLES:
    # Create default tenant network
    $0

    # Create custom tenant network
    $0 -t production -s 10.200.1.0/24 -g 10.200.1.1

    # List existing tenants
    $0 --list

    # Remove tenant network
    $0 --remove tenant1

EOF
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root"
    fi
}

check_ovn_running() {
    if ! ovn-nbctl --timeout=5 show >/dev/null 2>&1; then
        error "OVN Northbound database is not accessible. Please run 02-ovn-central-setup.sh first"
    fi
    
    if ! systemctl is-active --quiet ovn-controller; then
        error "OVN controller is not running"
    fi
    
    log "OVN services are running"
}

validate_subnet() {
    local subnet="$1"
    
    # Basic CIDR validation
    if ! echo "$subnet" | grep -qE '^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$'; then
        error "Invalid subnet format: $subnet (expected: x.x.x.x/xx)"
    fi
    
    # Extract network and prefix
    local network=$(echo "$subnet" | cut -d'/' -f1)
    local prefix=$(echo "$subnet" | cut -d'/' -f2)
    
    # Validate prefix length
    if [[ $prefix -lt 8 || $prefix -gt 30 ]]; then
        error "Invalid prefix length: /$prefix (must be between /8 and /30)"
    fi
    
    log "Subnet $subnet validated"
}

validate_ip_in_subnet() {
    local ip="$1"
    local subnet="$2"
    
    # Use Python to validate IP is in subnet
    python3 -c "
import ipaddress
try:
    network = ipaddress.IPv4Network('$subnet', strict=False)
    ip = ipaddress.IPv4Address('$ip')
    if ip not in network:
        exit(1)
except:
    exit(1)
" || error "IP $ip is not in subnet $subnet"
}

check_tenant_exists() {
    local tenant_name="$1"
    
    if ovn-nbctl --timeout=5 ls-list | grep -q "^.*($tenant_name-switch)"; then
        return 0  # Tenant exists
    else
        return 1  # Tenant doesn't exist
    fi
}

list_tenants() {
    log "Listing existing tenant networks..."
    echo
    echo -e "${BLUE}=== Existing Tenant Networks ===${NC}"
    
    # List logical switches that match tenant pattern
    local switches=$(ovn-nbctl --timeout=5 ls-list | grep -E '\-switch\)$' | awk '{print $2}' | sed 's/[()]//g' | sed 's/-switch$//')
    
    if [[ -z "$switches" ]]; then
        echo "No tenant networks found."
        return
    fi
    
    printf "%-15s %-18s %-15s %-10s\n" "TENANT" "SUBNET" "GATEWAY" "PORTS"
    printf "%-15s %-18s %-15s %-10s\n" "------" "------" "-------" "-----"
    
    for tenant in $switches; do
        local switch_name="${tenant}-switch"
        local router_name="${tenant}-router"
        
        # Get subnet info from router port
        local subnet=$(ovn-nbctl --timeout=5 lrp-list "$router_name" 2>/dev/null | grep "${tenant}-router-port" | awk '{print $3}' || echo "N/A")
        local gateway=$(echo "$subnet" | cut -d'/' -f1 2>/dev/null || echo "N/A")
        
        # Count ports on switch
        local port_count=$(ovn-nbctl --timeout=5 lsp-list "$switch_name" 2>/dev/null | wc -l || echo "0")
        
        printf "%-15s %-18s %-15s %-10s\n" "$tenant" "$subnet" "$gateway" "$port_count"
    done
    
    echo
    echo -e "${BLUE}=== Logical Topology ===${NC}"
    ovn-nbctl --timeout=5 show
}

remove_tenant() {
    local tenant_name="$1"
    
    if ! check_tenant_exists "$tenant_name"; then
        error "Tenant '$tenant_name' does not exist"
    fi
    
    log "Removing tenant network: $tenant_name"
    
    local switch_name="${tenant_name}-switch"
    local router_name="${tenant_name}-router"
    local router_port="${tenant_name}-router-port"
    local switch_port="${tenant_name}-switch-port"
    
    # Remove all logical switch ports first
    local ports=$(ovn-nbctl --timeout=5 lsp-list "$switch_name" 2>/dev/null || true)
    if [[ -n "$ports" ]]; then
        while IFS= read -r port; do
            if [[ -n "$port" ]]; then
                log "Removing logical switch port: $port"
                ovn-nbctl --timeout=5 lsp-del "$port"
            fi
        done <<< "$ports"
    fi
    
    # Remove router port from switch
    ovn-nbctl --timeout=5 lsp-del "$switch_port" 2>/dev/null || true
    
    # Remove router port
    ovn-nbctl --timeout=5 lrp-del "$router_port" 2>/dev/null || true
    
    # Remove logical switch
    ovn-nbctl --timeout=5 ls-del "$switch_name" 2>/dev/null || true
    
    # Remove logical router
    ovn-nbctl --timeout=5 lr-del "$router_name" 2>/dev/null || true
    
    log "Tenant network '$tenant_name' removed successfully"
}

create_logical_switch() {
    local tenant_name="$1"
    local switch_name="${tenant_name}-switch"
    
    log "Creating logical switch: $switch_name"
    
    # Create logical switch
    ovn-nbctl --timeout=5 ls-add "$switch_name"
    
    # Set switch options
    ovn-nbctl --timeout=5 set Logical_Switch "$switch_name" \
        other_config:subnet="$TENANT_SUBNET" \
        other_config:exclude_ips="$GATEWAY_IP"
    
    log "Logical switch $switch_name created"
}

create_logical_router() {
    local tenant_name="$1"
    local router_name="${tenant_name}-router"
    
    log "Creating logical router: $router_name"
    
    # Create logical router
    ovn-nbctl --timeout=5 lr-add "$router_name"
    
    log "Logical router $router_name created"
}

connect_switch_to_router() {
    local tenant_name="$1"
    local switch_name="${tenant_name}-switch"
    local router_name="${tenant_name}-router"
    local router_port="${tenant_name}-router-port"
    local switch_port="${tenant_name}-switch-port"
    
    log "Connecting switch to router..."
    
    # Create router port
    ovn-nbctl --timeout=5 lrp-add "$router_name" "$router_port" \
        "02:ac:10:ff:01:30" "$GATEWAY_IP/$(echo $TENANT_SUBNET | cut -d'/' -f2)"
    
    # Create switch port and connect to router
    ovn-nbctl --timeout=5 lsp-add "$switch_name" "$switch_port"
    ovn-nbctl --timeout=5 lsp-set-type "$switch_port" router
    ovn-nbctl --timeout=5 lsp-set-options "$switch_port" router-port="$router_port"
    ovn-nbctl --timeout=5 lsp-set-addresses "$switch_port" "02:ac:10:ff:01:30"
    
    log "Switch connected to router successfully"
}

configure_dhcp() {
    local tenant_name="$1"
    local switch_name="${tenant_name}-switch"
    
    log "Configuring DHCP for tenant network..."
    
    # Create DHCP options
    local dhcp_uuid=$(ovn-nbctl --timeout=5 create DHCP_Options \
        cidr="$TENANT_SUBNET" \
        options="\"server_id\"=\"$GATEWAY_IP\" \"server_mac\"=\"02:ac:10:ff:01:30\" \"lease_time\"=\"3600\" \"router\"=\"$GATEWAY_IP\"")
    
    # Set DHCP range
    ovn-nbctl --timeout=5 set DHCP_Options "$dhcp_uuid" \
        options:server_id="$GATEWAY_IP" \
        options:server_mac="02:ac:10:ff:01:30" \
        options:lease_time="3600" \
        options:router="$GATEWAY_IP" \
        options:dns_server="8.8.8.8,8.8.4.4"
    
    log "DHCP configured for subnet $TENANT_SUBNET"
    echo "DHCP UUID: $dhcp_uuid"
}

create_tenant_network() {
    local tenant_name="$1"
    
    if check_tenant_exists "$tenant_name"; then
        error "Tenant '$tenant_name' already exists. Use --remove to delete it first."
    fi
    
    log "Creating tenant network: $tenant_name"
    log "Subnet: $TENANT_SUBNET"
    log "Gateway: $GATEWAY_IP"
    
    # Validate configuration
    validate_subnet "$TENANT_SUBNET"
    validate_ip_in_subnet "$GATEWAY_IP" "$TENANT_SUBNET"
    
    # Create network components
    create_logical_switch "$tenant_name"
    create_logical_router "$tenant_name"
    connect_switch_to_router "$tenant_name"
    configure_dhcp "$tenant_name"
    
    log "Tenant network '$tenant_name' created successfully"
}

create_tenant_info_file() {
    local tenant_name="$1"
    local info_file="/opt/ovn-scripts/tenant-${tenant_name}.info"
    
    cat > "$info_file" << EOF
# Tenant Network Information: $tenant_name
# Generated on: $(date)

TENANT_NAME="$tenant_name"
TENANT_SUBNET="$TENANT_SUBNET"
GATEWAY_IP="$GATEWAY_IP"
DHCP_START="$DHCP_START"
DHCP_END="$DHCP_END"

# OVN Component Names
LOGICAL_SWITCH="${tenant_name}-switch"
LOGICAL_ROUTER="${tenant_name}-router"
ROUTER_PORT="${tenant_name}-router-port"
SWITCH_PORT="${tenant_name}-switch-port"

# Usage Examples:
# List switch ports: ovn-nbctl lsp-list \$LOGICAL_SWITCH
# Show router info: ovn-nbctl lr-list
# Add VM port: ovn-nbctl lsp-add \$LOGICAL_SWITCH vm-port-name
EOF
    
    chmod 644 "$info_file"
    log "Tenant info saved to: $info_file"
}

display_tenant_status() {
    local tenant_name="$1"
    
    echo
    echo -e "${BLUE}=== Tenant Network Status: $tenant_name ===${NC}"
    echo "Subnet: $TENANT_SUBNET"
    echo "Gateway: $GATEWAY_IP"
    echo "DHCP Range: $DHCP_START - $DHCP_END"
    echo
    echo -e "${BLUE}=== OVN Components ===${NC}"
    echo "Logical Switch: ${tenant_name}-switch"
    echo "Logical Router: ${tenant_name}-router"
    echo
    echo -e "${BLUE}=== Network Topology ===${NC}"
    ovn-nbctl --timeout=5 show | grep -A 20 "${tenant_name}-"
    echo
    echo -e "${BLUE}=== Next Steps ===${NC}"
    echo "1. Run 04-vm-integration.sh to create VMs in this tenant network"
    echo "2. Run 05-namespace-isolation.sh for additional network namespace isolation"
    echo "3. Use 'ovn-nbctl lsp-add ${tenant_name}-switch <port-name>' to add VM ports"
}

# Parse command line arguments
TENANT_NAME="$DEFAULT_TENANT_NAME"
TENANT_SUBNET="$DEFAULT_TENANT_SUBNET"
GATEWAY_IP="$DEFAULT_GATEWAY_IP"
DHCP_START="$DEFAULT_DHCP_START"
DHCP_END="$DEFAULT_DHCP_END"
ACTION="create"

while [[ $# -gt 0 ]]; do
    case $1 in
        -t|--tenant)
            TENANT_NAME="$2"
            shift 2
            ;;
        -s|--subnet)
            TENANT_SUBNET="$2"
            # Auto-calculate gateway as first IP in subnet
            GATEWAY_IP=$(python3 -c "import ipaddress; print(str(list(ipaddress.IPv4Network('$2', strict=False).hosts())[0]))")
            shift 2
            ;;
        -g|--gateway)
            GATEWAY_IP="$2"
            shift 2
            ;;
        -d|--dhcp-range)
            IFS='-' read -r DHCP_START DHCP_END <<< "$2"
            shift 2
            ;;
        -l|--list)
            ACTION="list"
            shift
            ;;
        -r|--remove)
            ACTION="remove"
            TENANT_NAME="$2"
            shift 2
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

main() {
    check_root
    check_ovn_running
    
    case $ACTION in
        "create")
            create_tenant_network "$TENANT_NAME"
            create_tenant_info_file "$TENANT_NAME"
            display_tenant_status "$TENANT_NAME"
            ;;
        "list")
            list_tenants
            ;;
        "remove")
            remove_tenant "$TENANT_NAME"
            rm -f "/opt/ovn-scripts/tenant-${TENANT_NAME}.info"
            ;;
        *)
            error "Invalid action: $ACTION"
            ;;
    esac
}

# Execute main function
main "$@"