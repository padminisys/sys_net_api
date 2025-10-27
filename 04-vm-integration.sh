#!/bin/bash
#
# VM Integration Script for OVN Tenant Networks
# Creates and manages VMs connected to OVN logical switches
# Provides automated VM provisioning with network isolation
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Default configuration
DEFAULT_VM_NAME="test-vm"
DEFAULT_TENANT="tenant1"
DEFAULT_VM_MEMORY="1024"
DEFAULT_VM_VCPUS="1"
DEFAULT_VM_DISK_SIZE="10G"
DEFAULT_OS_VARIANT="debian11"
VM_IMAGES_DIR="/var/lib/libvirt/images"
VM_CONFIG_DIR="/opt/ovn-scripts/vms"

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

Create and manage VMs connected to OVN tenant networks.

OPTIONS:
    -n, --vm-name NAME      VM name (default: $DEFAULT_VM_NAME)
    -t, --tenant NAME       Tenant network name (default: $DEFAULT_TENANT)
    -m, --memory MB         Memory in MB (default: $DEFAULT_VM_MEMORY)
    -c, --vcpus NUM         Number of vCPUs (default: $DEFAULT_VM_VCPUS)
    -d, --disk-size SIZE    Disk size (default: $DEFAULT_VM_DISK_SIZE)
    -i, --iso-path PATH     Path to installation ISO
    -o, --os-variant TYPE   OS variant (default: $DEFAULT_OS_VARIANT)
    -l, --list              List VMs and their network connections
    -r, --remove NAME       Remove VM and cleanup network
    -s, --start NAME        Start VM
    -S, --stop NAME         Stop VM
    --create-port-only      Create OVN port without VM
    --attach-existing VM    Attach existing VM to tenant network
    -h, --help              Show this help message

EXAMPLES:
    # Create VM with default settings
    $0 -i /path/to/debian.iso

    # Create VM in specific tenant with custom specs
    $0 -n web-server -t production -m 2048 -c 2 -i /path/to/debian.iso

    # List all VMs and their networks
    $0 --list

    # Create only OVN port (for manual VM creation)
    $0 --create-port-only -n my-port -t tenant1

    # Attach existing VM to tenant network
    $0 --attach-existing existing-vm -t tenant1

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
    
    # Check libvirt
    if ! virsh version >/dev/null 2>&1; then
        error "libvirt is not running"
    fi
    
    # Check if tenant exists
    if [[ "$ACTION" != "list" ]] && [[ -n "$TENANT_NAME" ]]; then
        if ! ovn-nbctl --timeout=5 ls-list | grep -q "${TENANT_NAME}-switch"; then
            error "Tenant network '$TENANT_NAME' does not exist. Create it first with 03-tenant-network-setup.sh"
        fi
    fi
    
    log "Dependencies verified"
}

create_directories() {
    mkdir -p "$VM_CONFIG_DIR"
    mkdir -p "$VM_IMAGES_DIR"
    chmod 755 "$VM_CONFIG_DIR"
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
    
    # Get existing IPs from DHCP leases and static assignments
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

create_ovn_port() {
    local vm_name="$1"
    local tenant_name="$2"
    local mac_address="$3"
    local ip_address="$4"
    
    local switch_name="${tenant_name}-switch"
    local port_name="${vm_name}-port"
    
    log "Creating OVN logical switch port: $port_name"
    
    # Create logical switch port
    ovn-nbctl --timeout=5 lsp-add "$switch_name" "$port_name"
    
    # Set port addresses (MAC and IP)
    ovn-nbctl --timeout=5 lsp-set-addresses "$port_name" "$mac_address $ip_address"
    
    # Set port security
    ovn-nbctl --timeout=5 lsp-set-port-security "$port_name" "$mac_address $ip_address"
    
    # Get DHCP options UUID for the tenant
    local dhcp_uuid=$(ovn-nbctl --timeout=5 find DHCP_Options | grep -B5 -A5 "$(echo $TENANT_SUBNET | sed 's/\./\\./g')" | grep "^_uuid" | awk '{print $3}' | head -1)
    
    if [[ -n "$dhcp_uuid" ]]; then
        ovn-nbctl --timeout=5 lsp-set-dhcpv4-options "$port_name" "$dhcp_uuid"
        log "DHCP options configured for port $port_name"
    fi
    
    log "OVN port $port_name created with IP $ip_address"
    echo "$port_name"
}

create_ovs_port() {
    local vm_name="$1"
    local ovn_port_name="$2"
    
    local ovs_port_name="${vm_name}-ovs"
    local bridge_name="br-int"
    
    log "Creating OVS port: $ovs_port_name"
    
    # Create OVS port
    ovs-vsctl add-port "$bridge_name" "$ovs_port_name" -- \
        set interface "$ovs_port_name" type=internal -- \
        set interface "$ovs_port_name" external_ids:iface-id="$ovn_port_name"
    
    # Bring interface up
    ip link set "$ovs_port_name" up
    
    log "OVS port $ovs_port_name created and linked to OVN port $ovn_port_name"
    echo "$ovs_port_name"
}

create_vm_xml() {
    local vm_name="$1"
    local memory="$2"
    local vcpus="$3"
    local disk_path="$4"
    local mac_address="$5"
    local ovs_port_name="$6"
    local iso_path="$7"
    
    local xml_file="$VM_CONFIG_DIR/${vm_name}.xml"
    
    cat > "$xml_file" << EOF
<domain type='kvm'>
  <name>$vm_name</name>
  <uuid>$(uuidgen)</uuid>
  <memory unit='KiB'>$((memory * 1024))</memory>
  <currentMemory unit='KiB'>$((memory * 1024))</currentMemory>
  <vcpu placement='static'>$vcpus</vcpu>
  <os>
    <type arch='x86_64' machine='pc-i440fx-2.12'>hvm</type>
    <boot dev='cdrom'/>
    <boot dev='hd'/>
  </os>
  <features>
    <acpi/>
    <apic/>
  </features>
  <cpu mode='host-model' check='partial'/>
  <clock offset='utc'>
    <timer name='rtc' tickpolicy='catchup'/>
    <timer name='pit' tickpolicy='delay'/>
    <timer name='hpet' present='no'/>
  </clock>
  <on_poweroff>destroy</on_poweroff>
  <on_reboot>restart</on_reboot>
  <on_crash>destroy</on_crash>
  <pm>
    <suspend-to-mem enabled='no'/>
    <suspend-to-disk enabled='no'/>
  </pm>
  <devices>
    <emulator>/usr/bin/qemu-system-x86_64</emulator>
    <disk type='file' device='disk'>
      <driver name='qemu' type='qcow2'/>
      <source file='$disk_path'/>
      <target dev='vda' bus='virtio'/>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x07' function='0x0'/>
    </disk>
EOF

    # Add CDROM if ISO provided
    if [[ -n "$iso_path" ]]; then
        cat >> "$xml_file" << EOF
    <disk type='file' device='cdrom'>
      <driver name='qemu' type='raw'/>
      <source file='$iso_path'/>
      <target dev='hda' bus='ide'/>
      <readonly/>
      <address type='drive' controller='0' bus='0' target='0' unit='0'/>
    </disk>
EOF
    fi

    cat >> "$xml_file" << EOF
    <controller type='usb' index='0' model='ich9-ehci1'>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x05' function='0x7'/>
    </controller>
    <controller type='usb' index='0' model='ich9-uhci1'>
      <master startport='0'/>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x05' function='0x0' multifunction='on'/>
    </controller>
    <controller type='usb' index='0' model='ich9-uhci2'>
      <master startport='2'/>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x05' function='0x1'/>
    </controller>
    <controller type='usb' index='0' model='ich9-uhci3'>
      <master startport='4'/>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x05' function='0x2'/>
    </controller>
    <controller type='pci' index='0' model='pci-root'/>
    <controller type='ide' index='0'>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x01' function='0x1'/>
    </controller>
    <controller type='virtio-serial' index='0'>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x06' function='0x0'/>
    </controller>
    <interface type='bridge'>
      <mac address='$mac_address'/>
      <source bridge='$ovs_port_name'/>
      <virtualport type='openvswitch'/>
      <model type='virtio'/>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x03' function='0x0'/>
    </interface>
    <serial type='pty'>
      <target type='isa-serial' port='0'>
        <model name='isa-serial'/>
      </target>
    </serial>
    <console type='pty'>
      <target type='serial' port='0'/>
    </console>
    <channel type='unix'>
      <target type='virtio' name='org.qemu.guest_agent.0'/>
      <address type='virtio-serial' controller='0' bus='0' port='1'/>
    </channel>
    <input type='tablet' bus='usb'>
      <address type='usb' bus='0' port='1'/>
    </input>
    <input type='mouse' bus='ps2'/>
    <input type='keyboard' bus='ps2'/>
    <graphics type='vnc' port='-1' autoport='yes' listen='127.0.0.1'>
      <listen type='address' address='127.0.0.1'/>
    </graphics>
    <sound model='ich6'>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x04' function='0x0'/>
    </sound>
    <video>
      <model type='cirrus' vram='16384' heads='1' primary='yes'/>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x02' function='0x0'/>
    </video>
    <redirdev bus='usb' type='spicevmc'>
      <address type='usb' bus='0' port='2'/>
    </redirdev>
    <redirdev bus='usb' type='spicevmc'>
      <address type='usb' bus='0' port='3'/>
    </redirdev>
    <memballoon model='virtio'>
      <address type='pci' domain='0x0000' bus='0x00' slot='0x08' function='0x0'/>
    </memballoon>
  </devices>
</domain>
EOF
    
    log "VM XML configuration created: $xml_file"
    echo "$xml_file"
}

create_vm_disk() {
    local vm_name="$1"
    local disk_size="$2"
    
    local disk_path="$VM_IMAGES_DIR/${vm_name}.qcow2"
    
    if [[ -f "$disk_path" ]]; then
        warn "Disk already exists: $disk_path"
        echo "$disk_path"
        return
    fi
    
    log "Creating VM disk: $disk_path ($disk_size)"
    
    qemu-img create -f qcow2 "$disk_path" "$disk_size"
    chown libvirt-qemu:libvirt-qemu "$disk_path"
    chmod 644 "$disk_path"
    
    log "VM disk created: $disk_path"
    echo "$disk_path"
}

create_vm() {
    local vm_name="$1"
    local tenant_name="$2"
    local memory="$3"
    local vcpus="$4"
    local disk_size="$5"
    local iso_path="$6"
    
    log "Creating VM: $vm_name in tenant: $tenant_name"
    
    # Check if VM already exists
    if virsh list --all | grep -q " $vm_name "; then
        error "VM '$vm_name' already exists"
    fi
    
    # Generate MAC address and get IP
    local mac_address=$(generate_mac_address)
    local ip_address=$(get_next_ip_in_subnet "$tenant_name")
    
    log "Assigned IP: $ip_address, MAC: $mac_address"
    
    # Create OVN port
    local ovn_port_name=$(create_ovn_port "$vm_name" "$tenant_name" "$mac_address" "$ip_address")
    
    # Create OVS port
    local ovs_port_name=$(create_ovs_port "$vm_name" "$ovn_port_name")
    
    # Create VM disk
    local disk_path=$(create_vm_disk "$vm_name" "$disk_size")
    
    # Create VM XML
    local xml_file=$(create_vm_xml "$vm_name" "$memory" "$vcpus" "$disk_path" "$mac_address" "$ovs_port_name" "$iso_path")
    
    # Define VM in libvirt
    virsh define "$xml_file"
    
    # Save VM info
    create_vm_info_file "$vm_name" "$tenant_name" "$ip_address" "$mac_address" "$ovn_port_name" "$ovs_port_name"
    
    log "VM '$vm_name' created successfully"
    
    # Display connection info
    display_vm_info "$vm_name"
}

create_vm_info_file() {
    local vm_name="$1"
    local tenant_name="$2"
    local ip_address="$3"
    local mac_address="$4"
    local ovn_port_name="$5"
    local ovs_port_name="$6"
    
    local info_file="$VM_CONFIG_DIR/${vm_name}.info"
    
    cat > "$info_file" << EOF
# VM Information: $vm_name
# Generated on: $(date)

VM_NAME="$vm_name"
TENANT_NAME="$tenant_name"
IP_ADDRESS="$ip_address"
MAC_ADDRESS="$mac_address"
OVN_PORT_NAME="$ovn_port_name"
OVS_PORT_NAME="$ovs_port_name"

# Network Details
LOGICAL_SWITCH="${tenant_name}-switch"
LOGICAL_ROUTER="${tenant_name}-router"

# Management Commands
# Start VM: virsh start $vm_name
# Stop VM: virsh shutdown $vm_name
# Console: virsh console $vm_name
# VNC Info: virsh vncdisplay $vm_name
EOF
    
    chmod 644 "$info_file"
}

list_vms() {
    log "Listing VMs and their network connections..."
    echo
    echo -e "${BLUE}=== VM Network Status ===${NC}"
    
    printf "%-15s %-10s %-15s %-18s %-15s %-15s\n" "VM_NAME" "STATE" "TENANT" "IP_ADDRESS" "MAC_ADDRESS" "OVN_PORT"
    printf "%-15s %-10s %-15s %-18s %-15s %-15s\n" "-------" "-----" "------" "----------" "-----------" "--------"
    
    # List all VMs
    virsh list --all --name | while read vm_name; do
        if [[ -n "$vm_name" ]]; then
            local state=$(virsh domstate "$vm_name" 2>/dev/null || echo "unknown")
            local info_file="$VM_CONFIG_DIR/${vm_name}.info"
            
            if [[ -f "$info_file" ]]; then
                source "$info_file"
                printf "%-15s %-10s %-15s %-18s %-15s %-15s\n" \
                    "$vm_name" "$state" "$TENANT_NAME" "$IP_ADDRESS" "$MAC_ADDRESS" "$OVN_PORT_NAME"
            else
                printf "%-15s %-10s %-15s %-18s %-15s %-15s\n" \
                    "$vm_name" "$state" "N/A" "N/A" "N/A" "N/A"
            fi
        fi
    done
    
    echo
    echo -e "${BLUE}=== OVN Logical Switch Ports ===${NC}"
    ovn-nbctl --timeout=5 show | grep -E "(switch|port)"
}

remove_vm() {
    local vm_name="$1"
    
    log "Removing VM: $vm_name"
    
    local info_file="$VM_CONFIG_DIR/${vm_name}.info"
    
    # Stop VM if running
    if virsh list --name | grep -q "^$vm_name$"; then
        log "Stopping VM: $vm_name"
        virsh shutdown "$vm_name" || virsh destroy "$vm_name"
        sleep 5
    fi
    
    # Undefine VM
    if virsh list --all --name | grep -q "^$vm_name$"; then
        virsh undefine "$vm_name" --remove-all-storage 2>/dev/null || true
    fi
    
    # Clean up network components if info file exists
    if [[ -f "$info_file" ]]; then
        source "$info_file"
        
        # Remove OVS port
        ovs-vsctl del-port "$OVS_PORT_NAME" 2>/dev/null || true
        
        # Remove OVN port
        ovn-nbctl --timeout=5 lsp-del "$OVN_PORT_NAME" 2>/dev/null || true
        
        # Remove info file
        rm -f "$info_file"
    fi
    
    # Remove XML file
    rm -f "$VM_CONFIG_DIR/${vm_name}.xml"
    
    log "VM '$vm_name' removed successfully"
}

display_vm_info() {
    local vm_name="$1"
    local info_file="$VM_CONFIG_DIR/${vm_name}.info"
    
    if [[ ! -f "$info_file" ]]; then
        error "VM info file not found: $info_file"
    fi
    
    source "$info_file"
    
    echo
    echo -e "${BLUE}=== VM Information: $vm_name ===${NC}"
    echo "Tenant Network: $TENANT_NAME"
    echo "IP Address: $IP_ADDRESS"
    echo "MAC Address: $MAC_ADDRESS"
    echo "OVN Port: $OVN_PORT_NAME"
    echo "OVS Port: $OVS_PORT_NAME"
    echo
    echo -e "${BLUE}=== Management Commands ===${NC}"
    echo "Start VM: virsh start $vm_name"
    echo "Stop VM: virsh shutdown $vm_name"
    echo "Console: virsh console $vm_name"
    echo "VNC Display: virsh vncdisplay $vm_name"
    echo "VM Status: virsh domstate $vm_name"
    echo
    echo -e "${BLUE}=== Network Verification ===${NC}"
    echo "Ping test: ping $IP_ADDRESS"
    echo "OVN port status: ovn-nbctl lsp-get-addresses $OVN_PORT_NAME"
    echo "OVS port status: ovs-vsctl show | grep -A5 $OVS_PORT_NAME"
}

# Parse command line arguments
VM_NAME="$DEFAULT_VM_NAME"
TENANT_NAME="$DEFAULT_TENANT"
MEMORY="$DEFAULT_VM_MEMORY"
VCPUS="$DEFAULT_VM_VCPUS"
DISK_SIZE="$DEFAULT_VM_DISK_SIZE"
ISO_PATH=""
OS_VARIANT="$DEFAULT_OS_VARIANT"
ACTION="create"

while [[ $# -gt 0 ]]; do
    case $1 in
        -n|--vm-name)
            VM_NAME="$2"
            shift 2
            ;;
        -t|--tenant)
            TENANT_NAME="$2"
            shift 2
            ;;
        -m|--memory)
            MEMORY="$2"
            shift 2
            ;;
        -c|--vcpus)
            VCPUS="$2"
            shift 2
            ;;
        -d|--disk-size)
            DISK_SIZE="$2"
            shift 2
            ;;
        -i|--iso-path)
            ISO_PATH="$2"
            shift 2
            ;;
        -o|--os-variant)
            OS_VARIANT="$2"
            shift 2
            ;;
        -l|--list)
            ACTION="list"
            shift
            ;;
        -r|--remove)
            ACTION="remove"
            VM_NAME="$2"
            shift 2
            ;;
        -s|--start)
            ACTION="start"
            VM_NAME="$2"
            shift 2
            ;;
        -S|--stop)
            ACTION="stop"
            VM_NAME="$2"
            shift 2
            ;;
        --create-port-only)
            ACTION="create-port"
            shift
            ;;
        --attach-existing)
            ACTION="attach"
            VM_NAME="$2"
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
    check_dependencies
    create_directories
    
    case $ACTION in
        "create")
            if [[ -z "$ISO_PATH" ]]; then
                error "ISO path is required for VM creation. Use -i option."
            fi
            if [[ ! -f "$ISO_PATH" ]]; then
                error "ISO file not found: $ISO_PATH"
            fi
            create_vm "$VM_NAME" "$TENANT_NAME" "$MEMORY" "$VCPUS" "$DISK_SIZE" "$ISO_PATH"
            ;;
        "list")
            list_vms
            ;;
        "remove")
            remove_vm "$VM_NAME"
            ;;
        "start")
            virsh start "$VM_NAME"
            display_vm_info "$VM_NAME"
            ;;
        "stop")
            virsh shutdown "$VM_NAME"
            ;;
        "create-port")
            local mac_address=$(generate_mac_address)
            local ip_address=$(get_next_ip_in_subnet "$TENANT_NAME")
            create_ovn_port "$VM_NAME" "$TENANT_NAME" "$mac_address" "$ip_address"
            log "OVN port created: $VM_NAME-port with IP $ip_address"
            ;;
        *)
            error "Invalid action: $ACTION"
            ;;
    esac
}

# Execute main function
main "$@"