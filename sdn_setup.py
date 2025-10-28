#!/usr/bin/env python3
"""
SDN Infrastructure Setup
Minimal Python app to setup OVS/OVN/libvirt on remote Debian servers
"""

import sys
import time
import argparse

try:
    import paramiko
except ImportError:
    print("Installing required packages...")
    import subprocess
    subprocess.run([sys.executable, "-m", "pip", "install", "--break-system-packages", "paramiko"], check=True)
    import paramiko


class SDNSetup:
    def __init__(self, host, username, password, port=22):
        self.host = host
        self.username = username
        self.password = password
        self.port = port
        self.ssh = None
        
    def log(self, msg):
        print(f"[{time.strftime('%H:%M:%S')}] {msg}")
        
    def connect(self):
        try:
            self.ssh = paramiko.SSHClient()
            self.ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
            self.log(f"Connecting to {self.host}:{self.port} as {self.username}...")
            self.ssh.connect(
                hostname=self.host,
                port=self.port,
                username=self.username,
                password=self.password,
                timeout=30,
                allow_agent=False,
                look_for_keys=False
            )
            self.log(f"Connected to {self.host}")
            return True
        except Exception as e:
            self.log(f"Connection failed: {e}")
            self.log(f"Check: SSH service running, credentials correct, network connectivity")
            return False
            
    def run_cmd(self, cmd, sudo=False):
        if sudo:
            cmd = f"echo '{self.password}' | sudo -S {cmd}"
        stdin, stdout, stderr = self.ssh.exec_command(cmd, timeout=300)
        exit_code = stdout.channel.recv_exit_status()
        output = stdout.read().decode().strip()
        error = stderr.read().decode().strip()
        return exit_code, output, error
        
    def setup_system(self):
        self.log("Setting up system...")
        
        # Update system
        self.log("Updating packages...")
        self.run_cmd("apt-get update -qq", sudo=True)
        
        # Install basic packages
        basic_pkgs = [
            "curl", "wget", "gnupg", "ca-certificates", 
            "iproute2", "iputils-ping", "tcpdump", "jq"
        ]
        self.log("Installing basic packages...")
        self.run_cmd(f"apt-get install -y -qq {' '.join(basic_pkgs)}", sudo=True)
        
        return True
        
    def setup_ovs_ovn(self):
        self.log("Setting up OVS/OVN...")
        
        # Check if already installed
        exit_code, _, _ = self.run_cmd("systemctl is-active openvswitch-switch")
        if exit_code == 0:
            self.log("OVS already running")
            return True
            
        # Install OVS/OVN packages
        ovs_pkgs = [
            "openvswitch-switch", "openvswitch-common",
            "ovn-central", "ovn-host", "ovn-common"
        ]
        self.log("Installing OVS/OVN packages...")
        self.run_cmd(f"apt-get install -y -qq {' '.join(ovs_pkgs)}", sudo=True)
        
        # Start services
        self.run_cmd("systemctl enable openvswitch-switch", sudo=True)
        self.run_cmd("systemctl start openvswitch-switch", sudo=True)
        
        # Load kernel module
        self.run_cmd("modprobe openvswitch", sudo=True)
        
        # Make persistent
        self.run_cmd("echo 'openvswitch' > /etc/modules-load.d/ovs.conf", sudo=True)
        
        self.log("OVS/OVN setup complete")
        return True
        
    def setup_libvirt(self):
        self.log("Setting up libvirt...")
        
        # Check if already installed
        exit_code, _, _ = self.run_cmd("systemctl is-active libvirtd")
        if exit_code == 0:
            self.log("libvirt already running")
            return True
            
        # Install libvirt packages
        libvirt_pkgs = [
            "qemu-kvm", "libvirt-daemon-system", 
            "libvirt-clients", "bridge-utils"
        ]
        self.log("Installing libvirt packages...")
        self.run_cmd(f"apt-get install -y -qq {' '.join(libvirt_pkgs)}", sudo=True)
        
        # Start services
        self.run_cmd("systemctl enable libvirtd", sudo=True)
        self.run_cmd("systemctl start libvirtd", sudo=True)
        
        # Add user to libvirt and openvswitch groups
        self.run_cmd(f"usermod -aG libvirt {self.username}", sudo=True)
        self.run_cmd(f"usermod -aG openvswitch {self.username}", sudo=True)
        
        self.log("libvirt setup complete")
        return True
        
    def configure_networking(self):
        self.log("Configuring networking...")
        
        # Enable IP forwarding
        sysctl_conf = """
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
net.netfilter.nf_conntrack_max = 1048576
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
"""
        self.run_cmd(f"echo '{sysctl_conf}' > /etc/sysctl.d/99-sdn.conf", sudo=True)
        self.run_cmd("sysctl -p /etc/sysctl.d/99-sdn.conf", sudo=True)
        
        # Create directories
        dirs = ["/etc/ovn", "/var/log/ovn", "/var/lib/ovn", "/opt/sdn"]
        for d in dirs:
            self.run_cmd(f"mkdir -p {d}", sudo=True)
            
        # Fix permissions if ovn user exists
        exit_code, _, _ = self.run_cmd("id ovn")
        if exit_code == 0:
            self.run_cmd("chown -R ovn:ovn /var/log/ovn /var/lib/ovn /etc/ovn", sudo=True)
            
        self.log("Networking configured")
        return True
        
    def setup_ovn_central(self):
        self.log("Setting up OVN central...")
        
        # Initialize databases
        self.run_cmd("rm -f /var/lib/ovn/ovnnb_db.db /var/lib/ovn/ovnsb_db.db", sudo=True)
        
        # Create NB database
        self.run_cmd("sudo -u ovn ovsdb-tool create /var/lib/ovn/ovnnb_db.db /usr/share/ovn/ovn-nb.ovsschema", sudo=False)
        
        # Create SB database  
        self.run_cmd("sudo -u ovn ovsdb-tool create /var/lib/ovn/ovnsb_db.db /usr/share/ovn/ovn-sb.ovsschema", sudo=False)
        
        # Start NB database
        nb_cmd = """sudo -u ovn ovsdb-server \\
            --remote=punix:/var/run/ovn/ovnnb_db.sock \\
            --remote=ptcp:6641:127.0.0.1 \\
            --pidfile=/var/run/ovn/ovnnb_db.pid \\
            --detach \\
            --log-file=/var/log/ovn/ovnnb_db.log \\
            /var/lib/ovn/ovnnb_db.db"""
        self.run_cmd(nb_cmd, sudo=False)
        
        # Start SB database
        sb_cmd = """sudo -u ovn ovsdb-server \\
            --remote=punix:/var/run/ovn/ovnsb_db.sock \\
            --remote=ptcp:6642:127.0.0.1 \\
            --pidfile=/var/run/ovn/ovnsb_db.pid \\
            --detach \\
            --log-file=/var/log/ovn/ovnsb_db.log \\
            /var/lib/ovn/ovnsb_db.db"""
        self.run_cmd(sb_cmd, sudo=False)
        
        time.sleep(2)
        
        # Start northd
        northd_cmd = """sudo -u ovn ovn-northd \\
            --ovnnb-db=unix:/var/run/ovn/ovnnb_db.sock \\
            --ovnsb-db=unix:/var/run/ovn/ovnsb_db.sock \\
            --pidfile=/var/run/ovn/ovn-northd.pid \\
            --detach \\
            --log-file=/var/log/ovn/ovn-northd.log"""
        self.run_cmd(northd_cmd, sudo=False)
        
        # Configure OVN controller
        ovn_remote = "ovs-vsctl set open_vswitch . external_ids:ovn-remote=unix:/var/run/ovn/ovnsb_db.sock"
        ovn_encap = "ovs-vsctl set open_vswitch . external_ids:ovn-encap-type=geneve"
        ovn_ip = "ovs-vsctl set open_vswitch . external_ids:ovn-encap-ip=127.0.0.1"
        ovn_id = f"ovs-vsctl set open_vswitch . external_ids:system-id={self.host}"
        
        self.run_cmd(ovn_remote, sudo=True)
        self.run_cmd(ovn_encap, sudo=True)
        self.run_cmd(ovn_ip, sudo=True)
        self.run_cmd(ovn_id, sudo=True)
        
        # Start OVN controller
        self.run_cmd("systemctl enable ovn-controller", sudo=True)
        self.run_cmd("systemctl start ovn-controller", sudo=True)
        
        self.log("OVN central setup complete")
        return True
        
    def verify_setup(self):
        self.log("Verifying setup...")
        
        # Check OVS service first
        exit_code, output, error = self.run_cmd("systemctl is-active openvswitch-switch")
        if exit_code != 0:
            self.log(f"OVS service not active: {output} {error}")
            # Try to start it
            self.run_cmd("systemctl start openvswitch-switch", sudo=True)
            time.sleep(2)
            
        # Check OVS (use sudo for ovs-vsctl commands)
        exit_code, output, error = self.run_cmd("ovs-vsctl show", sudo=True)
        if exit_code != 0:
            self.log(f"ERROR: OVS not working - {error}")
            # Try to load kernel module and restart
            self.run_cmd("modprobe openvswitch", sudo=True)
            self.run_cmd("systemctl restart openvswitch-switch", sudo=True)
            time.sleep(3)
            exit_code, output, error = self.run_cmd("ovs-vsctl show", sudo=True)
            if exit_code != 0:
                self.log(f"ERROR: OVS still not working after restart - {error}")
                return False
            
        # Check OVN (use sudo for ovn commands)
        exit_code, output, error = self.run_cmd("ovn-nbctl show", sudo=True)
        if exit_code != 0:
            self.log(f"ERROR: OVN not working - {error}")
            return False
            
        # Check libvirt
        exit_code, output, error = self.run_cmd("virsh version")
        if exit_code != 0:
            self.log(f"ERROR: libvirt not working - {error}")
            return False
            
        # Check kernel module
        exit_code, output, error = self.run_cmd("lsmod | grep openvswitch")
        if exit_code != 0:
            self.log("WARNING: openvswitch module not loaded, trying to load...")
            self.run_cmd("modprobe openvswitch", sudo=True)
            
        self.log("Verification complete")
        return True
        
    def get_status(self):
        self.log("Getting system status...")
        
        # Service status
        services = ["openvswitch-switch", "libvirtd", "ovn-controller"]
        for svc in services:
            exit_code, output, _ = self.run_cmd(f"systemctl is-active {svc}")
            status = output if exit_code == 0 else "inactive"
            print(f"  {svc}: {status}")
            
        # Versions
        exit_code, output, _ = self.run_cmd("ovs-vsctl --version | head -1")
        if exit_code == 0:
            print(f"  OVS: {output}")
            
        exit_code, output, _ = self.run_cmd("ovn-nbctl --version | head -1")
        if exit_code == 0:
            print(f"  OVN: {output}")
            
    def setup_all(self):
        if not self.connect():
            return False
            
        try:
            steps = [
                self.setup_system,
                self.setup_ovs_ovn,
                self.setup_libvirt,
                self.configure_networking,
                self.setup_ovn_central,
                self.verify_setup
            ]
            
            for step in steps:
                if not step():
                    self.log("Setup failed")
                    return False
                    
            self.log("Setup completed successfully!")
            self.get_status()
            return True
            
        except Exception as e:
            self.log(f"Setup failed: {e}")
            return False
        finally:
            if self.ssh:
                self.ssh.close()


def main():
    parser = argparse.ArgumentParser(description='SDN Infrastructure Setup')
    parser.add_argument('host', help='Target server IP')
    parser.add_argument('-u', '--username', required=True, help='SSH username')
    parser.add_argument('-p', '--password', required=True, help='SSH password')
    parser.add_argument('--port', type=int, default=22, help='SSH port')
    
    args = parser.parse_args()
    
    setup = SDNSetup(args.host, args.username, args.password, args.port)
    success = setup.setup_all()
    
    if success:
        print("\n✅ SDN infrastructure setup completed!")
        print("\nReady for:")
        print("- Tenant networking")
        print("- VM creation with libvirt")
        print("- Network namespace isolation")
        print("- ACL and security groups (future)")
    else:
        print("\n❌ Setup failed!")
        
    return 0 if success else 1


if __name__ == "__main__":
    sys.exit(main())