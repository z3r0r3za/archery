# Arch Linux Guides

Various guides and scripts for installing and setting up Arch Linux.

1. [Arch Linux Install Guide](archlinux_install_guide.md) - (i3wm basic/default)
2. [Arch Linux Install Script](arch_install.sh) - clone to the installer ISO and run it to install arch/i3wm.
3. [Custom i3wm Config and more](i3_setup.sh) - i3wm and other configs, themes, etc. To be run after arch_install.sh (still in progress, but seems to be working ok).

When booted on an arch linux iso you can run the [arch_install.sh](arch_install.sh) to get a basic default i3wm setup (after installing git). Then if you want to see more i3, you can run the [i3_setup.sh](i3_setup.sh) right after that.

The install script has two options:

- **[1]** installs Arch with basic i3. The repository is copied to `~/Scripts/archery`, so you can run `i3_setup.sh` from there after logging in.
- **[2]** does the same, then runs `i3_setup.sh` for you so the custom i3 setup is ready on first boot. This needs the whole repository, not just `arch_install.sh`.

## Before you install

- **UEFI only.** `arch_install.sh` does not support legacy BIOS and will stop if the ISO wasn't booted in UEFI mode.
- **The disk you choose is completely erased.** The script lists the disks and asks you to type `YES` before it changes anything. SATA, NVMe and virtual disks all work.
- **The disk must be at least 40GB**: about 1GB for boot, 29GB for root and the rest for home.
- **Nvidia:** drivers are installed for GTX 16 / RTX cards and newer. Older cards use nouveau, and the legacy drivers are in the AUR.

## Virtual machines

Enable UEFI in the VM settings before booting the ISO. The guest tools are installed automatically when the VM is detected. You can also choose them with `./arch_install.sh vmware` or `./arch_install.sh virtualbox`.

| | Enable UEFI | Status |
|---|---|---|
| VMware | VM Settings > Options > Advanced > Firmware type: UEFI | Supported |
| VirtualBox | Settings > System > Enable EFI | **Untested** with the current version of the script |

_Updated with assistance from my talking rubber ducky (Claude Code - Anthropic)._
