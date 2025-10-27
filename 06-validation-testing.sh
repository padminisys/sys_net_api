#!/bin/bash
#
# OVN Tenant Network Validation and Testing Script
# Comprehensive testing suite for OVS/OVN tenant network setup
# Validates connectivity, isolation, and security features
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

# Test configuration
TEST_TENANT1="test-tenant1"
TEST_TENANT2="test-tenant2"
TEST_SUBNET1="10.100.1.0/24"
TEST_SUBNET2="10.100.2.0/24"
TEST_NS1="test-ns1"
TEST_NS2="test-ns2"
TEST_NS_CROSS="test-ns-cross"

log() {
    echo -e "${GREEN}[$(date +'%Y-%m-%d %H:%M:%S')] $1${NC}"
}

warn() {
    echo -e "${YELLOW}[$(date +'%Y-%m-%d %H:%M:%S')] WARNING: $1${NC}"
}

error() {
    echo -e "${RED}[$(date +'%Y-%m-%d %H:%M:%S')] ERROR: $1${NC}"
}

info() {
    echo -e "${BLUE}[$(date +'%Y-%m-%d %H:%M:%S')] INFO: $1${NC}"
}

test_pass() {
    echo -e "${GREEN}✓ PASS: $1${NC}"
}

test_fail() {
    echo -e "${RED}✗ FAIL: $1${NC}"
    return 1
}

test_skip() {
    echo -e "${YELLOW}⚠ SKIP: $1${NC}"
}

usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Comprehensive validation and testing suite for OVN tenant networks.

OPTIONS:
    --basic-tests           Run basic connectivity tests
    --isolation-tests       Run tenant isolation tests
    --performance-tests     Run basic performance tests
    --security-tests        Run security validation tests
    --cleanup-tests         Clean up test resources
    --full-suite           Run all tests
    --create-test-env      Create test environment
    --destroy-test-env     Destroy test environment
    -v, --verbose          Verbose output
    -h, --help             Show this help message

EXAMPLES:
    # Run full test suite
    $0 --full-suite

    # Run only basic connectivity tests
    $0 --basic-tests

    # Create test environment and run isolation tests
    $0 --create-test-env --isolation-tests

    # Clean up after testing
    $0 --cleanup-tests

EOF
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root"
    fi
}

check_dependencies() {
    local missing_deps=()
    
    # Check OVN
    if ! ovn-nbctl --timeout=5 show >/dev/null 2>&1; then
        missing_deps+=("OVN Northbound database")
    fi
    
    if ! systemctl is-active --quiet ovn-controller; then
        missing_deps+=("OVN controller")
    fi
    
    # Check OVS
    if ! ovs-vsctl show >/dev/null 2>&1; then
        missing_deps+=("Open vSwitch")
    fi
    
    # Check required tools
    for tool in ping traceroute iperf3 nmap; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            missing_deps+=("$tool")
        fi
    done
    
    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        error "Missing dependencies: ${missing_deps[*]}"
        info "Please run the setup scripts first or install missing tools"
        return 1
    fi
    
    log "All dependencies verified"
}

create_test_environment() {
    log "Creating test environment..."
    
    # Create test tenants
    info "Creating test tenant networks..."
    
    if ! ./03-tenant-network-setup.sh -t "$TEST_TENANT1" -s "$TEST_SUBNET1" >/dev/null 2>&1; then
        warn "Failed to create $TEST_TENANT1, may already exist"
    fi
    
    if ! ./03-tenant-network-setup.sh -t "$TEST_TENANT2" -s "$TEST_SUBNET2" >/dev/null 2>&1; then
        warn "Failed to create $TEST_TENANT2, may already exist"
    fi
    
    # Create test namespaces
    info "Creating test network namespaces..."
    
    if ! ./05-namespace-isolation.sh -n "$TEST_NS1" -t "$TEST_TENANT1" >/dev/null 2>&1; then
        warn "Failed to create $TEST_NS1, may already exist"
    fi
    
    if ! ./05-namespace-isolation.sh -n "$TEST_NS2" -t "$TEST_TENANT1" >/dev/null 2>&1; then
        warn "Failed to create $TEST_NS2, may already exist"
    fi
    
    if ! ./05-namespace-isolation.sh -n "$TEST_NS_CROSS" -t "$TEST_TENANT2" >/dev/null 2>&1; then
        warn "Failed to create $TEST_NS_CROSS, may already exist"
    fi
    
    sleep 3  # Allow time for network setup
    log "Test environment created"
}

destroy_test_environment() {
    log "Destroying test environment..."
    
    # Remove test namespaces
    ./05-namespace-isolation.sh -r "$TEST_NS1" >/dev/null 2>&1 || true
    ./05-namespace-isolation.sh -r "$TEST_NS2" >/dev/null 2>&1 || true
    ./05-namespace-isolation.sh -r "$TEST_NS_CROSS" >/dev/null 2>&1 || true
    
    # Remove test tenants
    ./03-tenant-network-setup.sh -r "$TEST_TENANT1" >/dev/null 2>&1 || true
    ./03-tenant-network-setup.sh -r "$TEST_TENANT2" >/dev/null 2>&1 || true
    
    log "Test environment destroyed"
}

test_ovn_basic_functionality() {
    echo
    echo -e "${CYAN}=== Testing OVN Basic Functionality ===${NC}"
    
    # Test OVN database connectivity
    if ovn-nbctl --timeout=5 show >/dev/null 2>&1; then
        test_pass "OVN Northbound database connectivity"
    else
        test_fail "OVN Northbound database connectivity"
        return 1
    fi
    
    if ovn-sbctl --timeout=5 show >/dev/null 2>&1; then
        test_pass "OVN Southbound database connectivity"
    else
        test_fail "OVN Southbound database connectivity"
        return 1
    fi
    
    # Test logical switch creation
    local test_switch="test-validation-switch"
    if ovn-nbctl --timeout=5 ls-add "$test_switch" && \
       ovn-nbctl --timeout=5 ls-list | grep -q "$test_switch"; then
        test_pass "Logical switch creation and listing"
        ovn-nbctl --timeout=5 ls-del "$test_switch"
    else
        test_fail "Logical switch creation and listing"
        return 1
    fi
    
    # Test logical router creation
    local test_router="test-validation-router"
    if ovn-nbctl --timeout=5 lr-add "$test_router" && \
       ovn-nbctl --timeout=5 lr-list | grep -q "$test_router"; then
        test_pass "Logical router creation and listing"
        ovn-nbctl --timeout=5 lr-del "$test_router"
    else
        test_fail "Logical router creation and listing"
        return 1
    fi
}

test_ovs_integration() {
    echo
    echo -e "${CYAN}=== Testing OVS Integration ===${NC}"
    
    # Test OVS bridge existence
    if ovs-vsctl show | grep -q "br-int"; then
        test_pass "OVS integration bridge exists"
    else
        test_fail "OVS integration bridge exists"
        return 1
    fi
    
    # Test OVN controller connection
    if ovs-vsctl get open_vswitch . external_ids:ovn-remote >/dev/null 2>&1; then
        test_pass "OVN controller configuration"
    else
        test_fail "OVN controller configuration"
        return 1
    fi
    
    # Test system-id configuration
    if ovs-vsctl get open_vswitch . external_ids:system-id >/dev/null 2>&1; then
        test_pass "OVS system-id configuration"
    else
        test_fail "OVS system-id configuration"
        return 1
    fi
}

test_tenant_network_connectivity() {
    echo
    echo -e "${CYAN}=== Testing Tenant Network Connectivity ===${NC}"
    
    # Test namespace existence
    if ip netns list | grep -q "$TEST_NS1"; then
        test_pass "Test namespace $TEST_NS1 exists"
    else
        test_fail "Test namespace $TEST_NS1 exists"
        return 1
    fi
    
    if ip netns list | grep -q "$TEST_NS2"; then
        test_pass "Test namespace $TEST_NS2 exists"
    else
        test_fail "Test namespace $TEST_NS2 exists"
        return 1
    fi
    
    # Get namespace IP addresses
    local ns1_info="/opt/ovn-scripts/netns/${TEST_NS1}.info"
    local ns2_info="/opt/ovn-scripts/netns/${TEST_NS2}.info"
    
    if [[ ! -f "$ns1_info" ]] || [[ ! -f "$ns2_info" ]]; then
        test_fail "Namespace info files not found"
        return 1
    fi
    
    source "$ns1_info"
    local ns1_ip="$IP_ADDRESS"
    local ns1_gw="$(source /opt/ovn-scripts/tenant-${TENANT_NAME}.info && echo $GATEWAY_IP)"
    
    source "$ns2_info"
    local ns2_ip="$IP_ADDRESS"
    
    # Test loopback connectivity
    if ip netns exec "$TEST_NS1" ping -c 1 -W 2 127.0.0.1 >/dev/null 2>&1; then
        test_pass "Namespace $TEST_NS1 loopback connectivity"
    else
        test_fail "Namespace $TEST_NS1 loopback connectivity"
    fi
    
    # Test gateway connectivity
    if ip netns exec "$TEST_NS1" ping -c 3 -W 2 "$ns1_gw" >/dev/null 2>&1; then
        test_pass "Namespace $TEST_NS1 gateway connectivity ($ns1_gw)"
    else
        test_fail "Namespace $TEST_NS1 gateway connectivity ($ns1_gw)"
    fi
    
    # Test inter-namespace connectivity within same tenant
    if ip netns exec "$TEST_NS1" ping -c 3 -W 2 "$ns2_ip" >/dev/null 2>&1; then
        test_pass "Inter-namespace connectivity within tenant ($ns1_ip -> $ns2_ip)"
    else
        test_fail "Inter-namespace connectivity within tenant ($ns1_ip -> $ns2_ip)"
    fi
}

test_tenant_isolation() {
    echo
    echo -e "${CYAN}=== Testing Tenant Isolation ===${NC}"
    
    # Get namespace info
    local ns1_info="/opt/ovn-scripts/netns/${TEST_NS1}.info"
    local ns_cross_info="/opt/ovn-scripts/netns/${TEST_NS_CROSS}.info"
    
    if [[ ! -f "$ns1_info" ]] || [[ ! -f "$ns_cross_info" ]]; then
        test_skip "Cross-tenant isolation test (missing namespace info)"
        return 0
    fi
    
    source "$ns1_info"
    local ns1_ip="$IP_ADDRESS"
    
    source "$ns_cross_info"
    local ns_cross_ip="$IP_ADDRESS"
    
    # Test that namespaces in different tenants cannot communicate
    if ! ip netns exec "$TEST_NS1" ping -c 2 -W 2 "$ns_cross_ip" >/dev/null 2>&1; then
        test_pass "Cross-tenant isolation ($ns1_ip -X-> $ns_cross_ip)"
    else
        test_fail "Cross-tenant isolation ($ns1_ip -X-> $ns_cross_ip)"
        return 1
    fi
    
    # Test reverse direction
    if ! ip netns exec "$TEST_NS_CROSS" ping -c 2 -W 2 "$ns1_ip" >/dev/null 2>&1; then
        test_pass "Cross-tenant isolation reverse ($ns_cross_ip -X-> $ns1_ip)"
    else
        test_fail "Cross-tenant isolation reverse ($ns_cross_ip -X-> $ns1_ip)"
        return 1
    fi
}

test_network_performance() {
    echo
    echo -e "${CYAN}=== Testing Network Performance ===${NC}"
    
    # Get namespace IPs
    local ns1_info="/opt/ovn-scripts/netns/${TEST_NS1}.info"
    local ns2_info="/opt/ovn-scripts/netns/${TEST_NS2}.info"
    
    if [[ ! -f "$ns1_info" ]] || [[ ! -f "$ns2_info" ]]; then
        test_skip "Performance test (missing namespace info)"
        return 0
    fi
    
    source "$ns1_info"
    local ns1_ip="$IP_ADDRESS"
    
    source "$ns2_info"
    local ns2_ip="$IP_ADDRESS"
    
    # Test latency
    local latency=$(ip netns exec "$TEST_NS1" ping -c 10 -W 2 "$ns2_ip" 2>/dev/null | \
                   grep "avg" | awk -F'/' '{print $5}' | cut -d' ' -f1)
    
    if [[ -n "$latency" ]]; then
        if (( $(echo "$latency < 5.0" | bc -l) )); then
            test_pass "Low latency between namespaces (${latency}ms)"
        else
            warn "High latency between namespaces (${latency}ms)"
        fi
    else
        test_skip "Latency measurement (ping failed)"
    fi
    
    # Test basic throughput with netcat if available
    if command -v nc >/dev/null 2>&1; then
        # Start simple echo server in ns2
        ip netns exec "$TEST_NS2" nc -l -p 8080 -e /bin/cat &
        local nc_pid=$!
        sleep 1
        
        # Test connection from ns1
        if echo "test" | ip netns exec "$TEST_NS1" nc "$ns2_ip" 8080 | grep -q "test"; then
            test_pass "TCP connectivity test (netcat)"
        else
            test_fail "TCP connectivity test (netcat)"
        fi
        
        # Clean up
        kill $nc_pid 2>/dev/null || true
    else
        test_skip "TCP connectivity test (netcat not available)"
    fi
}

test_security_features() {
    echo
    echo -e "${CYAN}=== Testing Security Features ===${NC}"
    
    # Test port security
    local ns1_info="/opt/ovn-scripts/netns/${TEST_NS1}.info"
    if [[ -f "$ns1_info" ]]; then
        source "$ns1_info"
        
        # Check if port security is enabled
        local port_security=$(ovn-nbctl --timeout=5 lsp-get-port-security "$OVN_PORT_NAME" 2>/dev/null)
        if [[ -n "$port_security" ]]; then
            test_pass "Port security enabled for $OVN_PORT_NAME"
        else
            test_fail "Port security enabled for $OVN_PORT_NAME"
        fi
        
        # Check MAC address binding
        if echo "$port_security" | grep -q "$MAC_ADDRESS"; then
            test_pass "MAC address binding in port security"
        else
            test_fail "MAC address binding in port security"
        fi
        
        # Check IP address binding
        if echo "$port_security" | grep -q "$IP_ADDRESS"; then
            test_pass "IP address binding in port security"
        else
            test_fail "IP address binding in port security"
        fi
    else
        test_skip "Port security test (namespace info not found)"
    fi
    
    # Test DHCP security
    local tenant_info="/opt/ovn-scripts/tenant-${TEST_TENANT1}.info"
    if [[ -f "$tenant_info" ]]; then
        source "$tenant_info"
        
        # Check DHCP options exist
        local dhcp_options=$(ovn-nbctl --timeout=5 find DHCP_Options | grep -c "cidr.*$TENANT_SUBNET" || echo "0")
        if [[ "$dhcp_options" -gt 0 ]]; then
            test_pass "DHCP options configured for tenant network"
        else
            test_fail "DHCP options configured for tenant network"
        fi
    else
        test_skip "DHCP security test (tenant info not found)"
    fi
}

test_ovn_trace_functionality() {
    echo
    echo -e "${CYAN}=== Testing OVN Trace Functionality ===${NC}"
    
    # Get namespace info for tracing
    local ns1_info="/opt/ovn-scripts/netns/${TEST_NS1}.info"
    local ns2_info="/opt/ovn-scripts/netns/${TEST_NS2}.info"
    
    if [[ ! -f "$ns1_info" ]] || [[ ! -f "$ns2_info" ]]; then
        test_skip "OVN trace test (missing namespace info)"
        return 0
    fi
    
    source "$ns1_info"
    local ns1_ip="$IP_ADDRESS"
    local ns1_mac="$MAC_ADDRESS"
    local switch_name="$LOGICAL_SWITCH"
    
    source "$ns2_info"
    local ns2_ip="$IP_ADDRESS"
    local ns2_mac="$MAC_ADDRESS"
    
    # Test ovn-trace for ICMP packet
    local trace_output=$(ovn-trace --timeout=5 "$switch_name" \
        "inport==\"${TEST_NS1}-port\" && eth.src==$ns1_mac && eth.dst==$ns2_mac && ip4.src==$ns1_ip && ip4.dst==$ns2_ip && ip.proto==1" 2>/dev/null)
    
    if [[ -n "$trace_output" ]] && echo "$trace_output" | grep -q "output"; then
        test_pass "OVN trace functionality (ICMP packet simulation)"
    else
        test_fail "OVN trace functionality (ICMP packet simulation)"
    fi
}

run_basic_tests() {
    log "Running basic functionality tests..."
    
    test_ovn_basic_functionality
    test_ovs_integration
    test_tenant_network_connectivity
    test_ovn_trace_functionality
}

run_isolation_tests() {
    log "Running tenant isolation tests..."
    
    test_tenant_isolation
}

run_performance_tests() {
    log "Running performance tests..."
    
    test_network_performance
}

run_security_tests() {
    log "Running security tests..."
    
    test_security_features
}

run_full_suite() {
    log "Running full test suite..."
    
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}  OVN Tenant Network Validation Suite  ${NC}"
    echo -e "${BLUE}========================================${NC}"
    
    local start_time=$(date +%s)
    local tests_passed=0
    local tests_failed=0
    
    # Run all test categories
    if run_basic_tests; then
        ((tests_passed++))
    else
        ((tests_failed++))
    fi
    
    if run_isolation_tests; then
        ((tests_passed++))
    else
        ((tests_failed++))
    fi
    
    if run_performance_tests; then
        ((tests_passed++))
    else
        ((tests_failed++))
    fi
    
    if run_security_tests; then
        ((tests_passed++))
    else
        ((tests_failed++))
    fi
    
    local end_time=$(date +%s)
    local duration=$((end_time - start_time))
    
    echo
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}           Test Results Summary         ${NC}"
    echo -e "${BLUE}========================================${NC}"
    echo "Test Categories Passed: $tests_passed"
    echo "Test Categories Failed: $tests_failed"
    echo "Total Duration: ${duration}s"
    echo
    
    if [[ $tests_failed -eq 0 ]]; then
        echo -e "${GREEN}🎉 All test categories passed!${NC}"
        return 0
    else
        echo -e "${RED}❌ Some test categories failed.${NC}"
        return 1
    fi
}

# Parse command line arguments
ACTION=""
VERBOSE=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --basic-tests)
            ACTION="basic"
            shift
            ;;
        --isolation-tests)
            ACTION="isolation"
            shift
            ;;
        --performance-tests)
            ACTION="performance"
            shift
            ;;
        --security-tests)
            ACTION="security"
            shift
            ;;
        --full-suite)
            ACTION="full"
            shift
            ;;
        --create-test-env)
            ACTION="create-env"
            shift
            ;;
        --destroy-test-env)
            ACTION="destroy-env"
            shift
            ;;
        --cleanup-tests)
            ACTION="cleanup"
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            error "Unknown option: $1"
            usage
            exit 1
            ;;
    esac
done

# Default action
if [[ -z "$ACTION" ]]; then
    ACTION="full"
fi

main() {
    check_root
    check_dependencies
    
    case $ACTION in
        "basic")
            run_basic_tests
            ;;
        "isolation")
            create_test_environment
            run_isolation_tests
            ;;
        "performance")
            create_test_environment
            run_performance_tests
            ;;
        "security")
            run_security_tests
            ;;
        "full")
            create_test_environment
            run_full_suite
            ;;
        "create-env")
            create_test_environment
            ;;
        "destroy-env"|"cleanup")
            destroy_test_environment
            ;;
        *)
            error "Invalid action: $ACTION"
            exit 1
            ;;
    esac
}

# Execute main function
main "$@"