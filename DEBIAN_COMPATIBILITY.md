# Debian Version Compatibility Notes

## Supported Debian Versions

This OVN tenant network setup has been tested and is compatible with:

- **Debian 11 (Bullseye)** - Stable, fully supported
- **Debian 12 (Bookworm)** - Stable, fully supported  
- **Debian 13 (Trixie)** - Testing, supported with automatic package adaptation
- **Debian Sid (Unstable)** - Supported with automatic package adaptation

## Version-Specific Adaptations

### Debian 13 (Trixie) and Sid (Unstable)

The setup scripts automatically detect and adapt to package availability differences:

#### Package Differences Handled:
- `software-properties-common` - Not available in testing/unstable, automatically skipped
- `python3-ovs` - May not be available, falls back to `python3-openvswitch`
- `virtinst` and `virt-manager` - Optional packages, skipped if not available
- `netcat-openbsd` - Falls back to `netcat` if not available
- `traceroute` - Falls back to `inetutils-traceroute` if not available

#### Python Package Installation:
- Uses `--break-system-packages` flag for pip3 when needed (Debian testing/unstable requirement)
- Falls back to standard pip3 installation if the flag is not supported

## Fixed Issues

### Issue: `software-properties-common` Package Not Found
**Error**: `E: Unable to locate package software-properties-common`

**Solution**: The base setup script now automatically detects package availability and skips packages that don't exist in your Debian version.

### Issue: Python Package Installation Restrictions
**Error**: `error: externally-managed-environment`

**Solution**: The script now uses the `--break-system-packages` flag when needed for Debian testing/unstable.

## Running the Setup

The setup process is identical regardless of Debian version:

```bash
# Make scripts executable
chmod +x *.sh

# Run complete setup
sudo ./setup.sh --full-install --with-demo --validate
```

The scripts will automatically:
1. Detect your Debian version
2. Adapt package installation to your system
3. Provide warnings for testing/unstable versions
4. Skip unavailable packages gracefully
5. Use appropriate fallback packages when needed

## Verification

After installation, verify everything is working:

```bash
# Check OVS/OVN status
sudo systemctl status openvswitch-switch ovn-central ovn-controller

# Run validation tests
sudo ./06-validation-testing.sh --full-suite
```

## Troubleshooting

If you encounter package-related issues:

1. **Update package lists**: `sudo apt update`
2. **Check package availability**: `apt-cache show <package-name>`
3. **Review script output**: The scripts provide detailed logging about package adaptations
4. **Check system logs**: `journalctl -u openvswitch-switch -u ovn-central`

## Contributing

If you encounter compatibility issues with other Debian versions or derivatives, please:

1. Note the specific version and error
2. Check if packages have different names
3. Submit an issue with the adaptation needed

The scripts are designed to be easily extensible for additional Debian versions and derivatives.