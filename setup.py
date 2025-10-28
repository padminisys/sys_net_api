#!/usr/bin/env python3
"""
Setup script for SDN Infrastructure
"""

import subprocess
import sys
import os

def install_dependencies():
    """Install required dependencies"""
    try:
        # Try to install with --break-system-packages for Debian testing
        subprocess.run([
            sys.executable, "-m", "pip", "install", 
            "--break-system-packages", "-r", "requirements.txt"
        ], check=True)
        print("✅ Dependencies installed successfully")
    except subprocess.CalledProcessError:
        try:
            # Fallback to regular pip install
            subprocess.run([
                sys.executable, "-m", "pip", "install", 
                "-r", "requirements.txt"
            ], check=True)
            print("✅ Dependencies installed successfully")
        except subprocess.CalledProcessError:
            print("❌ Failed to install dependencies")
            print("Try: apt install python3-paramiko")
            return False
    return True

def make_executable():
    """Make the main script executable"""
    os.chmod("sdn_setup.py", 0o755)
    print("✅ Made sdn_setup.py executable")

def main():
    print("Setting up SDN Infrastructure application...")
    
    if not install_dependencies():
        return 1
        
    make_executable()
    
    print("\n🎉 Setup complete!")
    print("\nUsage:")
    print("  python3 sdn_setup.py <host> -u <username> -p <password>")
    print("\nExample:")
    print("  python3 sdn_setup.py 192.168.2.6 -u ramanuj -p your_password")
    
    return 0

if __name__ == "__main__":
    sys.exit(main())