#!/usr/bin/env bash

# ===================================================================
# Arch Linux Installation Script
# ===================================================================
# This script installs Arch Linux with basic i3 desktop environment,
# i3WM, xorg, systemd, themes, and configs. UEFI only.
# Author: z3r0r3za
# URL: https://github.com/z3r0r3za/archery
# Version: 1.1 Alpha
# ===================================================================

set -Eeuo pipefail

LOGFILE="$HOME/arch_install.log"
exec > >(tee "$LOGFILE") 2>&1

trap 'echo -e "\nERROR: installation failed at line $LINENO: $BASH_COMMAND\nThe new system is NOT complete. See $LOGFILE." >&2' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Smallest disk that fits the layout below (1GB boot, 30GB root, rest home).
MIN_DISK_GIB=40

cat <<EOF

#####################################################################
##                   Arch Linux Installation                       ##
#####################################################################

This script will install Arch Linux. It asks for the disk, hostname,
username and password, and shows a summary before changing anything.
The disk you choose will be COMPLETELY ERASED. It needs to be at
least ${MIN_DISK_GIB}GB.

Only UEFI is supported. On VMware or VirtualBox, enable UEFI/EFI in
the VM settings before installing.

VMware and VirtualBox are detected and their guest tools installed.
To choose them yourself, quit and run it again like this:
  arch_install.sh vmware
  arch_install.sh virtualbox

It also checks for Nvidia and will install drivers for GTX 16 / RTX
cards and newer.

Setup starts or stops when key is pressed (1, 2 or q):

  [1] Install Arch Linux with basic i3
  [2] Install Arch Linux with basic i3, then run i3_setup.sh so the
      custom i3 setup is ready on first boot (takes longer)
  [q] Quit without installing

Nothing is changed until you confirm the disk.

EOF

RUN_EXTRAS="no"
while true; do
    read -r -n1 -p "Enter option [1], [2] or press q to exit: " choice
    case "$choice" in
        1) echo -e "\nStart installation now"; break ;;
        2) echo -e "\nStart installation with i3 extras now"; RUN_EXTRAS="yes"; break ;;
        [Qq]) echo -e "\nExiting..."; exit 0 ;;
        *) echo -e "\nInvalid input. Please enter 1, 2 or q to exit.\n" ;;
    esac
done

# Check everything that can be checked before touching the disk.
if [[ $EUID -ne 0 ]]; then
    echo "This script must be run as root from the Arch Linux ISO."
    exit 1
fi

if [[ ! -d /sys/firmware/efi ]]; then
    echo "This system was not booted in UEFI mode. Legacy BIOS is not supported."
    echo "Enable UEFI in the firmware or VM settings, then boot the ISO again."
    exit 1
fi

if mountpoint -q /mnt; then
    echo "Something is already mounted on /mnt. Run 'umount -R /mnt' and try again."
    exit 1
fi

HAVE_REPO="no"
if [[ -f "$SCRIPT_DIR/i3_setup.sh" && -d "$SCRIPT_DIR/files" ]]; then HAVE_REPO="yes"; fi
if [[ "$RUN_EXTRAS" == "yes" && "$HAVE_REPO" == "no" ]]; then
    echo "Option 2 needs i3_setup.sh and the files directory next to this script."
    echo "Clone the whole repository and run it from there."
    exit 1
fi

# Virtual machine guest tools: from the argument, or detected.
VM_TYPE="${1:-}"
if [[ -z "$VM_TYPE" ]]; then
    case "$(systemd-detect-virt --vm || true)" in
        vmware) VM_TYPE="vmware" ;;
        oracle) VM_TYPE="virtualbox" ;;
        *) VM_TYPE="none" ;;
    esac
fi
case "$VM_TYPE" in
    vmware|virtualbox|none) ;;
    *) echo "Unknown option '$VM_TYPE'. Use vmware, virtualbox or none."; exit 1 ;;
esac

# Initialize and ping for connection.
loadkeys us || { echo "Failed to load US keyboard layout."; exit 1; }
echo -e "\n Testing internet connection with ping..."
if ! ping -c 3 archlinux.org &> /dev/null; then
    echo -e "\n No internet connection detected. Cannot proceed.\n"
    echo "Please connect to the internet and try again."
    exit 1
fi
echo -e "Online and ready to proceed...\n"

# Choose the disk. Leave out the one the ISO booted from.
LIVE_PART="$(findmnt -no SOURCE /run/archiso/bootmnt || true)"
LIVE_DISK=""
if [[ -b "$LIVE_PART" ]]; then
    LIVE_DISK="/dev/$(lsblk -dno PKNAME "$LIVE_PART")"
fi

DISKS=()
while read -r name type; do
    [[ "$type" == "disk" ]] || continue
    [[ "$name" =~ ^/dev/(sd[a-z]+|vd[a-z]+|nvme[0-9]+n[0-9]+|mmcblk[0-9]+)$ ]] || continue
    [[ "$name" != "$LIVE_DISK" ]] || continue
    DISKS+=("$name")
done < <(lsblk -dpno NAME,TYPE)

if [[ ${#DISKS[@]} -eq 0 ]]; then
    echo "No disks found to install to."
    exit 1
fi

echo "Available disks:"
for i in "${!DISKS[@]}"; do
    echo "  [$((i + 1))] $(lsblk -dpno NAME,SIZE,MODEL "${DISKS[$i]}")"
done
while true; do
    read -r -p "Enter the number of the disk to install to: " pick
    if [[ "$pick" =~ ^[0-9]{1,3}$ ]] && (( 10#$pick >= 1 && 10#$pick <= ${#DISKS[@]} )); then
        DISK="${DISKS[$((10#$pick - 1))]}"
        break
    fi
    echo "Invalid choice."
done

if (( $(blockdev --getsize64 "$DISK") < MIN_DISK_GIB * 1024 * 1024 * 1024 )); then
    echo "$DISK is too small. At least ${MIN_DISK_GIB}GB is needed."
    exit 1
fi

# Partitions are /dev/sda1 but /dev/nvme0n1p1.
if [[ "$DISK" =~ [0-9]$ ]]; then PART="${DISK}p"; else PART="$DISK"; fi

# Hostname, user and password.
while true; do
    read -r -p "Hostname [archery]: " NEW_HOST
    NEW_HOST="${NEW_HOST:-archery}"
    [[ "$NEW_HOST" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] && break
    echo "Use letters, numbers and dashes only."
done

while true; do
    read -r -p "Username: " NEW_USER
    if [[ ! "$NEW_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
        echo "Use lowercase letters, numbers, dashes and underscores only."
    elif getent passwd "$NEW_USER" > /dev/null; then
        echo "That name is used by the system. Choose another one."
    else
        break
    fi
done

ask_password() {
    local first second
    while true; do
        read -r -s -p "Password for $1: " first; echo
        read -r -s -p "Repeat password for $1: " second; echo
        if [[ -z "$first" ]]; then
            echo "The password can't be empty."
        elif [[ "$first" != "$second" ]]; then
            echo "The passwords don't match."
        else
            PASSWORD="$first"
            return
        fi
    done
}
ask_password "$NEW_USER"; USER_PASSWORD="$PASSWORD"
ask_password "root"; ROOT_PASSWORD="$PASSWORD"

cat <<EOF

  Disk:      $(lsblk -dpno NAME,SIZE,MODEL "$DISK")
  Hostname:  $NEW_HOST
  Username:  $NEW_USER
  VM tools:  $VM_TYPE
  i3 extras: $RUN_EXTRAS

Currently on $DISK:
$(lsblk -po NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$DISK")

ALL DATA ON $DISK WILL BE PERMANENTLY ERASED.

EOF
read -r -p "Type YES to erase $DISK and install: " confirm
if [[ "$confirm" != "YES" ]]; then
    echo "Nothing was changed. Exiting..."
    exit 0
fi

# Partition disk for UEFI.
parted "$DISK" --script \
  mklabel gpt \
  mkpart ESP fat32 1MiB 954MiB \
  set 1 esp on \
  mkpart primary ext4 954MiB 30GiB \
  mkpart primary ext4 30GiB 100%
partprobe "$DISK"
udevadm settle

# Format partitions.
mkfs.fat -F32 "${PART}1"
mkfs.ext4 -F "${PART}2"
mkfs.ext4 -F "${PART}3"

# Mount partitions.
mount "${PART}2" /mnt
mkdir /mnt/{boot,home}
mount -o fmask=0077,dmask=0077 "${PART}1" /mnt/boot
mount "${PART}3" /mnt/home

# mkinitcpio needs this file when the kernels are installed.
mkdir -p /mnt/etc
echo "KEYMAP=us" > /mnt/etc/vconsole.conf

# Install base system.
pacstrap -K /mnt base linux linux-headers linux-lts linux-lts-headers linux-firmware base-devel vim

# Generate fstab.
genfstab -U /mnt >> /mnt/etc/fstab

ROOT_UUID="$(blkid -s UUID -o value "${PART}2")"

# Write the second half of the install to a file and run it in the new system.
# The quoted 'CHROOT_EOF' means nothing in it is expanded here.
cat > /mnt/root/chroot_setup.sh <<'CHROOT_EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
trap 'echo "ERROR: setup inside the new system failed at line $LINENO: $BASH_COMMAND" >&2' ERR

NEW_USER="$1"
NEW_HOST="$2"
ROOT_UUID="$3"
VM_TYPE="$4"

# Locale, time, and hostname.
ln -sf /usr/share/zoneinfo/America/Los_Angeles /etc/localtime
hwclock --systohc
echo "en_US.UTF-8 UTF-8" >> /etc/locale.gen
locale-gen
echo "LANG=en_US.UTF-8" > /etc/locale.conf
echo "$NEW_HOST" > /etc/hostname
cat > /etc/hosts <<EOF
127.0.0.1    localhost
::1          localhost
127.0.1.1    $NEW_HOST.localdomain $NEW_HOST
EOF

# Systemd-boot setup. The firmware boot entry is added later, outside the chroot.
bootctl --variables=no install
mkdir -p /boot/loader/entries
cat > /boot/loader/loader.conf <<EOF
default arch.conf
timeout 5
console-mode max
editor no
EOF

cat > /boot/loader/entries/arch.conf <<EOF
title   Arch Linux
linux   /vmlinuz-linux
initrd  /initramfs-linux.img
options root=UUID=$ROOT_UUID rw
EOF

cat > /boot/loader/entries/arch-lts.conf <<EOF
title   Arch Linux (LTS)
linux   /vmlinuz-linux-lts
initrd  /initramfs-linux-lts.img
options root=UUID=$ROOT_UUID rw
EOF

# Install core packages to get started.
pacman -S --noconfirm --needed networkmanager pipewire pipewire-pulse pipewire-alsa sudo fastfetch \
  thunar terminator mousepad firefox zram-generator xorg-server xorg-xinit mesa xsel \
  pacman-contrib i3-wm i3status conky lightdm lightdm-slick-greeter dmenu rofi git \
  network-manager-applet picom numlockx dunst guake gedit flameshot wget \
  unzip unarchiver 7zip xorg-xclock feh filezilla adw-gtk-theme conky-manager2 \
  thunar-archive-plugin thunar-shares-plugin xorg-xrandr thunar-media-tags-plugin

# Install Nvidia if detected. Arch only packages the open kernel modules now,
# which need a Turing card (GTX 16 / RTX 20, device ID 1e00) or newer.
# The dkms package builds them for both linux and linux-lts.
NVIDIA_IDS="$(lspci -n | awk '$2 ~ /^03/ && $3 ~ /^10de:/ {print substr($3, 6)}')"
NVIDIA_OPEN="no"
for id in $NVIDIA_IDS; do
    if (( 16#$id >= 16#1e00 )); then NVIDIA_OPEN="yes"; fi
done
if [[ "$NVIDIA_OPEN" == "yes" ]]; then
    pacman -S --noconfirm --needed nvidia-open-dkms nvidia-utils nvidia-settings
elif [[ -n "$NVIDIA_IDS" ]]; then
    echo "NOTE: this Nvidia card is too old for the current driver. Using nouveau."
    echo "Legacy Nvidia drivers are available in the AUR."
fi

# Install virtual machine guest tools if needed.
case "$VM_TYPE" in
    vmware)
        pacman -S --noconfirm --needed open-vm-tools
        systemctl enable vmtoolsd.service vmware-vmblock-fuse.service
        ;;
    virtualbox)
        pacman -S --noconfirm --needed virtualbox-guest-utils
        systemctl enable vboxservice.service
        ;;
esac

# Enable networkmanager and lightdm.
systemctl enable NetworkManager
sed -i 's/^#greeter-session=.*/greeter-session=lightdm-slick-greeter/' /etc/lightdm/lightdm.conf
systemctl enable lightdm

# Append theme to environment.
if ! grep -q 'GTK_THEME="adw-gtk3-dark"' /etc/environment; then
    echo 'GTK_THEME="adw-gtk3-dark"' >> /etc/environment
fi

# User setup. Passwords are set after this script finishes.
useradd -m -G wheel -s /bin/bash "$NEW_USER"
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel
visudo -c

# zram config (activation happens after reboot)
cat > /etc/systemd/zram-generator.conf <<EOF
[zram0]
zram-size = ram/2
compression-algorithm = zstd
swap-priority = 100
EOF
CHROOT_EOF

arch-chroot /mnt bash /root/chroot_setup.sh "$NEW_USER" "$NEW_HOST" "$ROOT_UUID" "$VM_TYPE"
rm /mnt/root/chroot_setup.sh

# Add the firmware boot entry here, because bootctl can't find the partition
# from inside the chroot. Without it most firmware still finds the fallback
# loader (EFI/BOOT/BOOTX64.EFI), so this isn't fatal.
efibootmgr --create --disk "$DISK" --part 1 --label "Arch Linux" \
  --loader '\EFI\systemd\systemd-bootx64.efi' --unicode \
  || echo "WARNING: could not add a firmware boot entry. If it doesn't boot, select $DISK in the firmware."

# Piped in so the passwords are never written to a file or the log.
printf 'root:%s\n%s:%s\n' "$ROOT_PASSWORD" "$NEW_USER" "$USER_PASSWORD" | arch-chroot /mnt chpasswd

# Copy this repository to the new system, where i3_setup.sh expects it.
if [[ "$HAVE_REPO" == "yes" ]]; then
    mkdir -p "/mnt/home/$NEW_USER/Scripts/archery"
    cp -R "$SCRIPT_DIR/." "/mnt/home/$NEW_USER/Scripts/archery/"
    arch-chroot /mnt chown -R "$NEW_USER:$NEW_USER" "/home/$NEW_USER/Scripts"
fi

# Run i3_setup.sh as the new user. It uses sudo, so allow that without a
# password while it runs. The base system is already complete at this point,
# so a problem here is reported but doesn't stop the install.
EXTRAS_OK="no"
if [[ "$RUN_EXTRAS" == "yes" ]]; then
    echo -e "\nRunning i3_setup.sh for $NEW_USER...\n"
    TEMP_SUDOERS="/mnt/etc/sudoers.d/99-archery-setup"
    trap 'rm -f "$TEMP_SUDOERS"' EXIT
    echo "$NEW_USER ALL=(ALL:ALL) NOPASSWD: ALL" > "$TEMP_SUDOERS"
    chmod 440 "$TEMP_SUDOERS"
    if arch-chroot /mnt runuser -l "$NEW_USER" -c 'cd ~/Scripts/archery && bash ./i3_setup.sh --auto' < /dev/null; then
        EXTRAS_OK="yes"
    fi
    rm -f "$TEMP_SUDOERS"
fi

cp "$LOGFILE" /mnt/root/arch_install.log

umount -R /mnt

cat <<EOF

#####################################################################
##                    Installation finished                        ##
#####################################################################
Remove the ISO, reboot, and log in as $NEW_USER.
The install log was saved to /root/arch_install.log.

EOF

if [[ "$EXTRAS_OK" == "yes" ]]; then
    echo "The custom i3 setup is installed and will be ready when you log in."
elif [[ "$RUN_EXTRAS" == "yes" ]]; then
    echo "WARNING: Arch Linux is installed, but i3_setup.sh had problems."
    echo "Check ~/Scripts/i3_setup.log after logging in."
elif [[ "$HAVE_REPO" == "yes" ]]; then
    echo "To continue with the custom i3 setup after logging in:"
    echo "  cd ~/Scripts/archery && ./i3_setup.sh"
else
    echo "To continue with the custom i3 setup after logging in:"
    echo "  mkdir -p ~/Scripts && cd ~/Scripts"
    echo "  git clone https://github.com/z3r0r3za/archery"
    echo "  cd archery && ./i3_setup.sh"
fi
