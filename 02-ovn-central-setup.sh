#!/bin/bash
#
# OVN Central Controller Setup Script
# Configures OVN Northbound and Southbound databases
# Sets up ovn-northd daemon for centralized control
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Configuration variables
OVN_NB_PORT=6641
OVN_SB_PORT=6642
OVN_NB_DB_FILE="/var/lib/ovn/ovnnb_db.db"
OVN_SB_DB_FILE="/var/lib/ovn/ovnsb_db.db"
OVN_LOG_DIR="/var/log/ovn"
OVN_RUN_DIR="/var/run/ovn"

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

check_ovs_running() {
    if ! systemctl is-active --quiet openvswitch-switch; then
        error "Open vSwitch is not running. Please run 01-base-system-setup.sh first"
    fi
    log "Open vSwitch is running"
}

stop_existing_ovn_services() {
    log "Stopping existing OVN services..."
    
    # Stop services if they exist
    systemctl stop ovn-central 2>/dev/null || true
    systemctl stop ovn-northd 2>/dev/null || true
    systemctl stop ovn-nb-ovsdb 2>/dev/null || true
    systemctl stop ovn-sb-ovsdb 2>/dev/null || true
    
    # Kill any remaining processes
    pkill -f "ovn-northd" 2>/dev/null || true
    pkill -f "ovsdb-server.*ovnnb" 2>/dev/null || true
    pkill -f "ovsdb-server.*ovnsb" 2>/dev/null || true
    
    sleep 2
}

create_ovn_directories() {
    log "Creating OVN directories..."
    
    mkdir -p "$OVN_LOG_DIR"
    mkdir -p "$OVN_RUN_DIR"
    mkdir -p /var/lib/ovn
    mkdir -p /etc/ovn
    
    # Set proper ownership
    chown -R ovn:ovn "$OVN_LOG_DIR" "$OVN_RUN_DIR" /var/lib/ovn /etc/ovn
    chmod 755 "$OVN_LOG_DIR" "$OVN_RUN_DIR" /var/lib/ovn /etc/ovn
}

initialize_ovn_databases() {
    log "Initializing OVN databases..."
    
    # Remove existing database files
    rm -f "$OVN_NB_DB_FILE" "$OVN_SB_DB_FILE"
    
    # Create Northbound database
    sudo -u ovn ovsdb-tool create "$OVN_NB_DB_FILE" /usr/share/ovn/ovn-nb.ovsschema
    if [[ $? -ne 0 ]]; then
        error "Failed to create OVN Northbound database"
    fi
    
    # Create Southbound database
    sudo -u ovn ovsdb-tool create "$OVN_SB_DB_FILE" /usr/share/ovn/ovn-sb.ovsschema
    if [[ $? -ne 0 ]]; then
        error "Failed to create OVN Southbound database"
    fi
    
    log "OVN databases initialized successfully"
}

start_ovn_nb_database() {
    log "Starting OVN Northbound database server..."
    
    sudo -u ovn ovsdb-server \
        --remote=punix:/var/run/ovn/ovnnb_db.sock \
        --remote=ptcp:$OVN_NB_PORT:127.0.0.1 \
        --pidfile=/var/run/ovn/ovnnb_db.pid \
        --detach \
        --log-file="$OVN_LOG_DIR/ovnnb_db.log" \
        --unixctl=/var/run/ovn/ovnnb_db.ctl \
        "$OVN_NB_DB_FILE"
    
    # Wait for database to start
    sleep 2
    
    if ! pgrep -f "ovsdb-server.*ovnnb" >/dev/null; then
        error "Failed to start OVN Northbound database"
    fi
    
    log "OVN Northbound database started on port $OVN_NB_PORT"
}

start_ovn_sb_database() {
    log "Starting OVN Southbound database server..."
    
    sudo -u ovn ovsdb-server \
        --remote=punix:/var/run/ovn/ovnsb_db.sock \
        --remote=ptcp:$OVN_SB_PORT:127.0.0.1 \
        --pidfile=/var/run/ovn/ovnsb_db.pid \
        --detach \
        --log-file="$OVN_LOG_DIR/ovnsb_db.log" \
        --unixctl=/var/run/ovn/ovnsb_db.ctl \
        "$OVN_SB_DB_FILE"
    
    # Wait for database to start
    sleep 2
    
    if ! pgrep -f "ovsdb-server.*ovnsb" >/dev/null; then
        error "Failed to start OVN Southbound database"
    fi
    
    log "OVN Southbound database started on port $OVN_SB_PORT"
}

start_ovn_northd() {
    log "Starting OVN northd daemon..."
    
    sudo -u ovn ovn-northd \
        --ovnnb-db=unix:/var/run/ovn/ovnnb_db.sock \
        --ovnsb-db=unix:/var/run/ovn/ovnsb_db.sock \
        --pidfile=/var/run/ovn/ovn-northd.pid \
        --detach \
        --log-file="$OVN_LOG_DIR/ovn-northd.log"
    
    # Wait for northd to start
    sleep 2
    
    if ! pgrep -f "ovn-northd" >/dev/null; then
        error "Failed to start OVN northd daemon"
    fi
    
    log "OVN northd daemon started successfully"
}

configure_ovn_controller() {
    log "Configuring OVN controller on local host..."
    
    # Set OVN remote for local controller
    ovs-vsctl set open_vswitch . external_ids:ovn-remote=unix:/var/run/ovn/ovnsb_db.sock
    ovs-vsctl set open_vswitch . external_ids:ovn-encap-type=geneve
    ovs-vsctl set open_vswitch . external_ids:ovn-encap-ip=127.0.0.1
    ovs-vsctl set open_vswitch . external_ids:system-id=$(hostname)
    
    # Start OVN controller
    systemctl enable ovn-controller
    systemctl start ovn-controller
    
    if ! systemctl is-active --quiet ovn-controller; then
        error "Failed to start OVN controller"
    fi
    
    log "OVN controller configured and started"
}

create_systemd_services() {
    log "Creating systemd service files for OVN central services..."
    
    # OVN Northbound database service
    cat > /etc/systemd/system/ovn-nb-ovsdb.service << EOF
[Unit]
Description=OVN Northbound Database Server
After=network.target
Before=ovn-northd.service

[Service]
Type=forking
User=ovn
Group=ovn
ExecStart=/usr/bin/ovsdb-server \\
    --remote=punix:/var/run/ovn/ovnnb_db.sock \\
    --remote=ptcp:$OVN_NB_PORT:127.0.0.1 \\
    --pidfile=/var/run/ovn/ovnnb_db.pid \\
    --detach \\
    --log-file=$OVN_LOG_DIR/ovnnb_db.log \\
    --unixctl=/var/run/ovn/ovnnb_db.ctl \\
    $OVN_NB_DB_FILE
PIDFile=/var/run/ovn/ovnnb_db.pid
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

    # OVN Southbound database service
    cat > /etc/systemd/system/ovn-sb-ovsdb.service << EOF
[Unit]
Description=OVN Southbound Database Server
After=network.target
Before=ovn-northd.service

[Service]
Type=forking
User=ovn
Group=ovn
ExecStart=/usr/bin/ovsdb-server \\
    --remote=punix:/var/run/ovn/ovnsb_db.sock \\
    --remote=ptcp:$OVN_SB_PORT:127.0.0.1 \\
    --pidfile=/var/run/ovn/ovnsb_db.pid \\
    --detach \\
    --log-file=$OVN_LOG_DIR/ovnsb_db.log \\
    --unixctl=/var/run/ovn/ovnsb_db.ctl \\
    $OVN_SB_DB_FILE
PIDFile=/var/run/ovn/ovnsb_db.pid
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

    # OVN northd service
    cat > /etc/systemd/system/ovn-northd.service << EOF
[Unit]
Description=OVN Northd Daemon
After=ovn-nb-ovsdb.service ovn-sb-ovsdb.service
Requires=ovn-nb-ovsdb.service ovn-sb-ovsdb.service

[Service]
Type=forking
User=ovn
Group=ovn
ExecStart=/usr/bin/ovn-northd \\
    --ovnnb-db=unix:/var/run/ovn/ovnnb_db.sock \\
    --ovnsb-db=unix:/var/run/ovn/ovnsb_db.sock \\
    --pidfile=/var/run/ovn/ovn-northd.pid \\
    --detach \\
    --log-file=$OVN_LOG_DIR/ovn-northd.log
PIDFile=/var/run/ovn/ovn-northd.pid
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

    # OVN Central meta-service
    cat > /etc/systemd/system/ovn-central.service << EOF
[Unit]
Description=OVN Central Services
Wants=ovn-nb-ovsdb.service ovn-sb-ovsdb.service ovn-northd.service
After=ovn-nb-ovsdb.service ovn-sb-ovsdb.service ovn-northd.service

[Service]
Type=oneshot
ExecStart=/bin/true
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

    # Reload systemd and enable services
    systemctl daemon-reload
    systemctl enable ovn-nb-ovsdb ovn-sb-ovsdb ovn-northd ovn-central
    
    log "Systemd services created and enabled"
}

verify_ovn_central() {
    log "Verifying OVN central services..."
    
    # Check database connectivity
    if ! ovn-nbctl --timeout=5 show >/dev/null 2>&1; then
        error "Cannot connect to OVN Northbound database"
    fi
    
    if ! ovn-sbctl --timeout=5 show >/dev/null 2>&1; then
        error "Cannot connect to OVN Southbound database"
    fi
    
    # Check processes
    if ! pgrep -f "ovsdb-server.*ovnnb" >/dev/null; then
        error "OVN Northbound database is not running"
    fi
    
    if ! pgrep -f "ovsdb-server.*ovnsb" >/dev/null; then
        error "OVN Southbound database is not running"
    fi
    
    if ! pgrep -f "ovn-northd" >/dev/null; then
        error "OVN northd daemon is not running"
    fi
    
    if ! systemctl is-active --quiet ovn-controller; then
        error "OVN controller is not running"
    fi
    
    log "All OVN central services verified successfully"
}

display_status() {
    log "OVN Central setup completed successfully!"
    echo
    echo -e "${BLUE}=== OVN Central Status ===${NC}"
    echo "Northbound DB: $(pgrep -f 'ovsdb-server.*ovnnb' >/dev/null && echo 'Running' || echo 'Stopped') (Port: $OVN_NB_PORT)"
    echo "Southbound DB: $(pgrep -f 'ovsdb-server.*ovnsb' >/dev/null && echo 'Running' || echo 'Stopped') (Port: $OVN_SB_PORT)"
    echo "OVN northd: $(pgrep -f 'ovn-northd' >/dev/null && echo 'Running' || echo 'Stopped')"
    echo "OVN controller: $(systemctl is-active ovn-controller)"
    echo
    echo -e "${BLUE}=== Database Connection Tests ===${NC}"
    echo "NB Database: $(ovn-nbctl --timeout=3 show >/dev/null 2>&1 && echo 'Connected' || echo 'Failed')"
    echo "SB Database: $(ovn-sbctl --timeout=3 show >/dev/null 2>&1 && echo 'Connected' || echo 'Failed')"
    echo
    echo -e "${BLUE}=== Log Files ===${NC}"
    echo "NB Database: $OVN_LOG_DIR/ovnnb_db.log"
    echo "SB Database: $OVN_LOG_DIR/ovnsb_db.log"
    echo "OVN northd: $OVN_LOG_DIR/ovn-northd.log"
    echo
    echo -e "${BLUE}=== Next Steps ===${NC}"
    echo "1. Run 03-tenant-network-setup.sh to create tenant networks"
    echo "2. Use 'ovn-nbctl show' to view logical network topology"
    echo "3. Use 'ovn-sbctl show' to view physical network bindings"
}

main() {
    log "Starting OVN Central Controller setup..."
    
    check_root
    check_ovs_running
    stop_existing_ovn_services
    create_ovn_directories
    initialize_ovn_databases
    start_ovn_nb_database
    start_ovn_sb_database
    start_ovn_northd
    configure_ovn_controller
    create_systemd_services
    verify_ovn_central
    display_status
    
    log "OVN Central Controller setup completed successfully!"
}

# Execute main function
main "$@"