#!/bin/bash
#
# Network Namespace Isolation Script
# Creates isolated network namespaces connected to OVN tenant networks
# Provides additional security layer for containerized workloads
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Default configuration
DEFAULT_NS_NAME="tenant-ns"
DEFAULT_TENANT="tenant1"
NETNS_CONFIG_DIR="/opt/ovn-scripts/netns"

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

Create and manage network namespaces connected to OVN tenant networks.

OPTIONS:
    -n, --namespace NAME    Network namespace name (default: $DEFAULT_NS_NAME)
    -t, --tenant NAME       Tenant network name (default: $DEFAULT_TENANT)
    -i, --ip-address IP     Static IP address (auto-assigned if not specified)
    -l, --list              List network namespaces and their connections
    -r, --remove NAME       Remove network namespace
    -e, --exec NAME CMD     Execute command in namespace
    -s, --shell NAME        Open shell in namespace
    --create-container NS   Create container-ready namespace with full isolation
    --bridge-mode           Use bridge mode instead of OVS integration
    -h, --help              Show this help message

EXAMPLES:
    # Create namespace connected to tenant network
    $0 -n web-ns -t production

    # Create namespace with static IP
    $0 -n db-ns -t production -i 10.200.1.50

    # List all namespaces
    $0 --list

    # Execute command in namespace
    $0 --exec web-ns "ip addr show"

    # Open shell in namespace
    $0 --shell web-ns

    # Create container-ready namespace
    $0 --create-container container-ns -t tenant1

    # Remove namespace
    $0 --remove web-ns

EOF
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root"
    fi
}

check_dependencies() {
    # Check OVN
    if ! ovn-nbctl --timeout=5 show >/dev/null 2>&1; then
        error "OVN is not accessible. Please run setup scripts first."
    fi
    
    # Check if tenant exists
    if [[ "$ACTION" != "list" ]] && [[ -n "$TENANT_NAME" ]]; then
        if ! ovn-nbctl --timeout=5 ls-list | grep -q "${TENANT_NAME}-switch"; then
            error "Tenant network '$TENANT_NAME' does not exist. Create it first with 03-tenant-network-setup.sh"
        fi
    fi
    
    # Check iproute2 tools
    if ! command -v ip >/dev/null 2>&1; then
        error "iproute2 tools not found. Please install iproute2 package."
    fi
    
    log "Dependencies verified"
}

create_directories() {
    mkdir -p "$NETNS_CONFIG_DIR"
    chmod 755 "$NETNS_CONFIG_DIR"
}

generate_mac_address() {
    # Generate a random MAC address with OUI 52:54:00 (QEMU/KVM)
    printf "52:54:00:%02x:%02x:%02x\n" $((RANDOM%256)) $((RANDOM%256)) $((RANDOM%256))
}

get_next_ip_in_subnet() {
    local tenant_name="$1"
    local tenant_info="/opt/ovn-scripts/tenant-${tenant_name}.info"
    
    if [[ ! -f "$tenant_info" ]]; then
        error "Tenant info file not found: $tenant_info"
    fi
    
    source "$tenant_info"
    
    # Get existing IPs from OVN ports
    local used_ips=$(ovn-nbctl --timeout=5 lsp-list "${tenant_name}-switch" | while read port; do
        if [[ -n "$port" ]]; then
            ovn-nbctl --timeout=5 lsp-get-addresses "$port" 2>/dev/null | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' || true
        fi
    done | sort -u)
    
    # Find next available IP
    python3 -c "
import ipaddress
import sys

network = ipaddress.IPv4Network('$TENANT_SUBNET', strict=False)
used_ips = set('''$used_ips'''.strip().split('\n')) if '''$used_ips'''.strip() else set()
used_ips.add('$GATEWAY_IP')  # Exclude gateway

for ip in network.hosts():
    if str(ip) not in used_ips:
        print(str(ip))
        sys.exit(0)

print('No available IPs', file=sys.stderr)
sys.exit(1)
"
}

create_ovn_port_for_namespace() {
    local ns_name="$1"
    local tenant_name="$2"
    local mac_address="$3"
    local ip_address="$4"
    
    local switch_name="${tenant_name}-switch"
    local port_name="${ns_name}-port"
    
    log "Creating OVN logical switch port: $port_name"
    
    # Create logical switch port
    ovn-nbctl --timeout=5 lsp-add "$switch_name" "$port_name"
    
    # Set port addresses (MAC and IP)
    ovn-nbctl --timeout=5 lsp-set-addresses "$port_name" "$mac_address $ip_address"
    
    # Set port security
    ovn-nbctl --timeout=5 lsp-set-port-security "$port_name" "$mac_address $ip_address"
    
    # Configure DHCP if available
    local dhcp_uuid=$(ovn-nbctl --timeout=5 find DHCP_Options | grep -B5 -A5 "$(echo $TENANT_SUBNET | sed 's/\./\\./g')" | grep "^_uuid" | awk '{print $3}' | head -1)
    
    if [[ -n "$dhcp_uuid" ]]; then
        ovn-nbctl --timeout=5 lsp-set-dhcpv4-options "$port_name" "$dhcp_uuid"
        log "DHCP options configured for port $port_name"
    fi
    
    log "OVN port $port_name created with IP $ip_address"
    echo "$port_name"
}

create_veth_pair() {
    local ns_name="$1"
    local veth_host="${ns_name}-host"
    local veth_ns="${ns_name}-ns"
    
    log "Creating veth pair: $veth_host <-> $veth_ns"
    
    # Create veth pair
    ip link add "$veth_host" type veth peer name "$veth_ns"
    
    # Move one end to namespace
    ip link set "$veth_ns" netns "$ns_name"
    
    # Bring up host side
    ip link set "$veth_host" up
    
    log "Veth pair created successfully"
    echo "$veth_host:$veth_ns"
}

connect_namespace_to_ovs() {
    local ns_name="$1"
    local ovn_port_name="$2"
    local veth_host="$3"
    
    local bridge_name="br-int"
    
    log "Connecting namespace to OVS bridge: $bridge_name"
    
    # Add veth to OVS bridge
    ovs-vsctl add-port "$bridge_name" "$veth_host" -- \
        set interface "$veth_host" external_ids:iface-id="$ovn_port_name"
    
    log "Namespace connected to OVS bridge via $veth_host"
}

configure_namespace_network() {
    local ns_name="$1"
    local veth_ns="$2"
    local ip_address="$3"
    local gateway_ip="$4"
    local subnet_prefix="$5"
    
    log "Configuring network inside namespace: $ns_name"
    
    # Configure interface inside namespace
    ip netns exec "$ns_name" ip link set "$veth_ns" up
    ip netns exec "$ns_name" ip addr add "$ip_address/$subnet_prefix" dev "$veth_ns"
    
    # Set default route
    ip netns exec "$ns_name" ip route add default via "$gateway_ip"
    
    # Configure loopback
    ip netns exec "$ns_name" ip link set lo up
    
    log "Network configured in namespace $ns_name"
}

create_namespace() {
    local ns_name="$1"
    local tenant_name="$2"
    local ip_address="$3"
    local container_mode="$4"
    
    log "Creating network namespace: $ns_name"
    
    # Check if namespace already exists
    if ip netns list | grep -q "^$ns_name"; then
        error "Network namespace '$ns_name' already exists"
    fi
    
    # Get tenant information
    local tenant_info="/opt/ovn-scripts/tenant-${tenant_name}.info"
    if [[ ! -f "$tenant_info" ]]; then
        error "Tenant info file not found: $tenant_info"
    fi
    source "$tenant_info"
    
    # Auto-assign IP if not provided
    if [[ -z "$ip_address" ]]; then
        ip_address=$(get_next_ip_in_subnet "$tenant_name")
    fi
    
    # Validate IP is in tenant subnet
    local subnet_prefix=$(echo "$TENANT_SUBNET" | cut -d'/' -f2)
    python3 -c "
import ipaddress
try:
    network = ipaddress.IPv4Network('$TENANT_SUBNET', strict=False)
    ip = ipaddress.IPv4Address('$ip_address')
    if ip not in network:
        exit(1)
except:
    exit(1)
" || error "IP $ip_address is not in tenant subnet $TENANT_SUBNET"
    
    log "Assigned IP: $ip_address in subnet: $TENANT_SUBNET"
    
    # Generate MAC address
    local mac_address=$(generate_mac_address)
    
    # Create network namespace
    ip netns add "$ns_name"
    
    # Create OVN port
    local ovn_port_name=$(create_ovn_port_for_namespace "$ns_name" "$tenant_name" "$mac_address" "$ip_address")
    
    # Create veth pair
    local veth_pair=$(create_veth_pair "$ns_name")
    local veth_host=$(echo "$veth_pair" | cut -d':' -f1)
    local veth_ns=$(echo "$veth_pair" | cut -d':' -f2)
    
    # Connect to OVS
    connect_namespace_to_ovs "$ns_name" "$ovn_port_name" "$veth_host"
    
    # Configure network inside namespace
    configure_namespace_network "$ns_name" "$veth_ns" "$ip_address" "$GATEWAY_IP" "$subnet_prefix"
    
    # Additional container-mode configuration
    if [[ "$container_mode" == "true" ]]; then
        configure_container_namespace "$ns_name"
    fi
    
    # Save namespace info
    create_namespace_info_file "$ns_name" "$tenant_name" "$ip_address" "$mac_address" "$ovn_port_name" "$veth_host" "$veth_ns"
    
    log "Network namespace '$ns_name' created successfully"
    display_namespace_info "$ns_name"
}

configure_container_namespace() {
    local ns_name="$1"
    
    log "Configuring container-ready namespace: $ns_name"
    
    # Mount proc filesystem
    ip netns exec "$ns_name" mount -t proc proc /proc 2>/dev/null || true
    
    # Create basic directory structure
    ip netns exec "$ns_name" mkdir -p /tmp /var/tmp 2>/dev/null || true
    
    # Set hostname
    ip netns exec "$ns_name" hostname "$ns_name" 2>/dev/null || true
    
    log "Container namespace configuration completed"
}

create_namespace_info_file() {
    local ns_name="$1"
    local tenant_name="$2"
    local ip_address="$3"
    local mac_address="$4"
    local ovn_port_name="$5"
    local veth_host="$6"
    local veth_ns="$7"
    
    local info_file="$NETNS_CONFIG_DIR/${ns_name}.info"
    
    cat > "$info_file" << EOF
# Network Namespace Information: $ns_name
# Generated on: $(date)

NS_NAME="$ns_name"
TENANT_NAME="$tenant_name"
IP_ADDRESS="$ip_address"
MAC_ADDRESS="$mac_address"
OVN_PORT_NAME="$ovn_port_name"
VETH_HOST="$veth_host"
VETH_NS="$veth_ns"

# Network Details
LOGICAL_SWITCH="${tenant_name}-switch"
LOGICAL_ROUTER="${tenant_name}-router"

# Management Commands
# Execute in namespace: ip netns exec $ns_name <command>
# Shell in namespace: ip netns exec $ns_name /bin/bash
# List processes: ip netns pids $ns_name
# Network status: ip netns exec $ns_name ip addr show
EOF
    
    chmod 644 "$info_file"
}

list_namespaces() {
    log "Listing network namespaces and their connections..."
    echo
    echo -e "${BLUE}=== Network Namespace Status ===${NC}"
    
    printf "%-15s %-15s %-18s %-15s %-15s %-10s\n" "NAMESPACE" "TENANT" "IP_ADDRESS" "MAC_ADDRESS" "OVN_PORT" "STATUS"
    printf "%-15s %-15s %-18s %-15s %-15s %-10s\n" "---------" "------" "----------" "-----------" "--------" "------"
    
    # List all namespaces
    ip netns list | while read ns_name; do
        if [[ -n "$ns_name" ]]; then
            local info_file="$NETNS_CONFIG_DIR/${ns_name}.info"
            local status="active"
            
            # Check if namespace is actually accessible
            if ! ip netns exec "$ns_name" ip link show >/dev/null 2>&1; then
                status="error"
            fi
            
            if [[ -f "$info_file" ]]; then
                source "$info_file"
                printf "%-15s %-15s %-18s %-15s %-15s %-10s\n" \
                    "$ns_name" "$TENANT_NAME" "$IP_ADDRESS" "$MAC_ADDRESS" "$OVN_PORT_NAME" "$status"
            else
                printf "%-15s %-15s %-18s %-15s %-15s %-10s\n" \
                    "$ns_name" "N/A" "N/A" "N/A" "N/A" "$status"
            fi
        fi
    done
    
    echo
    echo -e "${BLUE}=== OVS Bridge Ports ===${NC}"
    ovs-vsctl show | grep -E "(Bridge|Port|Interface)" | head -20
}

remove_namespace() {
    local ns_name="$1"
    
    log "Removing network namespace: $ns_name"
    
    local info_file="$NETNS_CONFIG_DIR/${ns_name}.info"
    
    # Clean up network components if info file exists
    if [[ -f "$info_file" ]]; then
        source "$info_file"
        
        # Remove OVS port
        ovs-vsctl del-port "$VETH_HOST" 2>/dev/null || true
        
        # Remove OVN port
        ovn-nbctl --timeout=5 lsp-del "$OVN_PORT_NAME" 2>/dev/null || true
        
        # Remove info file
        rm -f "$info_file"
    fi
    
    # Remove network namespace (this also removes veth interfaces)
    ip netns del "$ns_name" 2>/dev/null || true
    
    log "Network namespace '$ns_name' removed successfully"
}

execute_in_namespace() {
    local ns_name="$1"
    local command="$2"
    
    if ! ip netns list | grep -q "^$ns_name"; then
        error "Network namespace '$ns_name' does not exist"
    fi
    
    log "Executing in namespace $ns_name: $command"
    ip netns exec "$ns_name" $command
}

shell_in_namespace() {
    local ns_name="$1"
    
    if ! ip netns list | grep -q "^$ns_name"; then
        error "Network namespace '$ns_name' does not exist"
    fi
    
    log "Opening shell in namespace: $ns_name"
    echo "Type 'exit' to return to host namespace"
    ip netns exec "$ns_name" /bin/bash
}

display_namespace_info() {
    local ns_name="$1"
    local info_file="$NETNS_CONFIG_DIR/${ns_name}.info"
    
    if [[ ! -f "$info_file" ]]; then
        error "Namespace info file not found: $info_file"
    fi
    
    source "$info_file"
    
    echo
    echo -e "${BLUE}=== Network Namespace Information: $ns_name ===${NC}"
    echo "Tenant Network: $TENANT_NAME"
    echo "IP Address: $IP_ADDRESS"
    echo "MAC Address: $MAC_ADDRESS"
    echo "OVN Port: $OVN_PORT_NAME"
    echo "Host Interface: $VETH_HOST"
    echo "Namespace Interface: $VETH_NS"
    echo
    echo -e "${BLUE}=== Management Commands ===${NC}"
    echo "Execute command: ip netns exec $ns_name <command>"
    echo "Open shell: ip netns exec $ns_name /bin/bash"
    echo "Network status: ip netns exec $ns_name ip addr show"
    echo "Routing table: ip netns exec $ns_name ip route show"
    echo "Test connectivity: ip netns exec $ns_name ping $GATEWAY_IP"
    echo
    echo -e "${BLUE}=== Network Test ===${NC}"
    echo "Testing namespace connectivity..."
    if ip netns exec "$ns_name" ping -c 1 -W 2 "$GATEWAY_IP" >/dev/null 2>&1; then
        echo -e "${GREEN}✓ Gateway connectivity: OK${NC}"
    else
        echo -e "${RED}✗ Gateway connectivity: FAILED${NC}"
    fi
}

# Parse command line arguments
NS_NAME="$DEFAULT_NS_NAME"
TENANT_NAME="$DEFAULT_TENANT"
IP_ADDRESS=""
ACTION="create"
CONTAINER_MODE="false"
COMMAND=""

while [[ $# -gt 0 ]]; do
    case $1 in
        -n|--namespace)
            NS_NAME="$2"
            shift 2
            ;;
        -t|--tenant)
            TENANT_NAME="$2"
            shift 2
            ;;
        -i|--ip-address)
            IP_ADDRESS="$2"
            shift 2
            ;;
        -l|--list)
            ACTION="list"
            shift
            ;;
        -r|--remove)
            ACTION="remove"
            NS_NAME="$2"
            shift 2
            ;;
        -e|--exec)
            ACTION="exec"
            NS_NAME="$2"
            COMMAND="$3"
            shift 3
            ;;
        -s|--shell)
            ACTION="shell"
            NS_NAME="$2"
            shift 2
            ;;
        --create-container)
            ACTION="create"
            CONTAINER_MODE="true"
            NS_NAME="$2"
            shift 2
            ;;
        --bridge-mode)
            warn "Bridge mode not implemented yet, using OVS integration"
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

main() {
    check_root
    check_dependencies
    create_directories
    
    case $ACTION in
        "create")
            create_namespace "$NS_NAME" "$TENANT_NAME" "$IP_ADDRESS" "$CONTAINER_MODE"
            ;;
        "list")
            list_namespaces
            ;;
        "remove")
            remove_namespace "$NS_NAME"
            ;;
        "exec")
            if [[ -z "$COMMAND" ]]; then
                error "Command is required for exec action"
            fi
            execute_in_namespace "$NS_NAME" "$COMMAND"
            ;;
        "shell")
            shell_in_namespace "$NS_NAME"
            ;;
        *)
            error "Invalid action: $ACTION"
            ;;
    esac
}

# Execute main function
main "$@"