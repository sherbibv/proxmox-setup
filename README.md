# proxmox-setup

Setup notes and helper scripts for Proxmox VE, Proxmox Backup Server, a Docker VM, and related services.

> **Read before applying:** these notes include storage, kernel cmdline, PCI passthrough and power-management changes that can make a host unbootable or devices unavailable if applied incorrectly. Back up your Proxmox configuration (`/etc/pve`, `/etc/network/interfaces`, kernel cmdline, `/etc/modprobe.d`, `/etc/modules*`) and VM backups first. Verify every device ID, UUID and path on your own host. Kernel/Proxmox versions and hardware differ, so treat commands as examples rather than copy-paste rules.

Thanks to [tteck](https://github.com/tteck/Proxmox) for the Proxmox helper scripts.

## Host

### Backups

Configuring Proxmox Backup Server to easily restore backed-up VMs and CTs

1. Navigate to ```Datacenter > Storage > Add > Proxmox Backup Server```
2. Use PBS login details (`root@pam`), the datastore name, and the corresponding fingerprint.
3. Configure backup schedules in ```Datacenter > Backup > Add ```
4. For ```Storage``` select the newly created PBS storage ID
5. Configure schedule and what VMs and CTs to backup


### Powertop

Installing and configuring Powertop to optimize power consumption on the Proxmox VE host.

1. Install powertop: `apt-get install -y powertop`.
2. Create a systemd service at `/etc/systemd/system/powertop.service`:

```
[Unit]
Description=Auto-tune power savings (oneshot)

[Service]
Type=oneshot
ExecStart=/usr/sbin/powertop --auto-tune
ExecStart=/bin/sh -c "echo 'on' > '/sys/bus/pci/devices/0000:00:16.0/power/control'"
RemainAfterExit=true

[Install]
WantedBy=multi-user.target
```

In the example above, the extra `ExecStart` sets power/control to `on` for PCI device `0000:00:16.0`. That line is **host/device-specific**: omit it or replace the device ID with your own. The generic Ansible-managed unit in [`ansible/files/powertop.service`](ansible/files/powertop.service) does not include the PCI override.

Enable the service:

```bash
systemctl daemon-reload
systemctl enable --now powertop.service
```


### ASPM optimizations

First identify which devices do not have ASPM enabled by inspecting the output of:

```bash
lspci -vv | awk '/ASPM/{print $0}' RS= | grep -P '(^[a-z0-9:.]+|ASPM )'
```

For this scenario device `00:01.0` needs ASPM enabled.
After identifying the device, create an executable script at `/root/aspm-script.sh` that enables ASPM for your hardware. The script is host/device-specific and is not included in this repository.

Create a systemd service at `/etc/systemd/system/aspm-script.service` to run it after boot:

```
[Unit]
Description=Enable ASPM
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/root/aspm-script.sh
RemainAfterExit=true

[Install]
WantedBy=multi-user.target
```

**Optional:** to force ASPM, add `pcie_aspm=force` to `GRUB_CMDLINE_LINUX_DEFAULT` in `/etc/default/grub` (or the equivalent Proxmox kernel cmdline) and update the bootloader. Forcing ASPM can cause instability on some hardware; test carefully.

**Note:** see [this Reddit post](https://www.reddit.com/r/debian/comments/8c6ytj/active_state_power_management_aspm/) for more details about the process.

### Scrutiny Spoke

Install the collector using the existing tutorial: [Scrutiny Spoke setup](https://github.com/AnalogJ/scrutiny/blob/master/docs/INSTALL_HUB_SPOKE.md). Set up a scheduler that pushes data to the Scrutiny hub.

Create a systemd timer at `/etc/systemd/system/scrutiny.timer`:

```
[Unit]
Description=Scrutiny scheduler

[Timer]
OnUnitActiveSec=120m
OnBootSec=120m
Persistent=true

[Install]
WantedBy=timers.target
```

Create the service at `/etc/systemd/system/scrutiny.service`:

```
[Unit]
Description=Scrutiny job

[Service]
Type=oneshot
ExecStart=/opt/scrutiny/bin/scrutiny-collector-metrics-linux-amd64 run --host-id "HOST_NAME" --api-endpoint "http://SCRUTINY_HOST:SCRUTINY_PORT"

[Install]
WantedBy=multi-user.target
```

Replace `SCRUTINY_HOST` and `SCRUTINY_PORT` with the existing Scrutiny instance details, and `HOST_NAME` with the machine name for better visualization in the Scrutiny WebUI. This is especially important when running multiple machines with the same type of drive.

Enable the timer:

```bash
systemctl daemon-reload
systemctl enable --now scrutiny.timer
```

The same steps need to be done inside the `OMV VM` so that the media drives report their SMART metrics to Scrutiny.

### Drive configuration

The drives were passed to the `[VM-ID]` using the following command:
```
qm set <VM-ID> --virtioX /dev/disk/by-uuid/<UUID>
```
Where `<UUID>` is obtained by running:

```bash
ls -l /dev/disk/by-uuid/
```

This lists the available drives and their UUID values. UUIDs are preferred over device names. Replace `--virtioX` with the corresponding slot (`--virtio0` through `--virtio15`).

Note: this is no longer required since the media drives are passed through via the ASMedia Technology Inc. ASM1166 Serial ATA Controller.

### ASMedia Technology Inc. ASM1166 Serial ATA Controller Passthrough

To passthrough the controller to ```OMV VM``` the following steps are required.

Edit the boot config (either grub or systemd-boot) and add ```intel_iommu=on iommu=pt``` if missing. In my case it was ```/etc/kernel/cmdline```.
Add the following lines to `/etc/modules` if missing:
```
vfio
vfio_iommu_type1
vfio_pci
```

To prevent the card from being used by the system, add the following lines to `/etc/modprobe.d/vfio.conf`:
```
options vfio-pci ids=1b21:1166,2116:2116
softdep ahci pre: vfio-pci
```
Note: replace `1b21:1166` with your controller ID (from `lspci -nn`).
Note: If the file `vfio.conf` already exists for iGPU/GPU configuration, add the IDs separated by commas to the `ids=` field and keep `softdep ahci pre: vfio-pci` on a separate line, for example:

```
options vfio-pci ids=10de:2504,10de:228e,1b21:1166,2116:2116
softdep ahci pre: vfio-pci
```
Here you can see I had my Nvidia GPU configured beforehand.

Run ```update-initramfs -u -k all``` and reboot.

After the reboot you can passthrough the controller to ```OMV VM``` by going to ```Hardware``` -> ```Add``` -> ```PCIE Device``` -> ```Raw device```, and select the SATA Controller from the list.

Reference: [1](https://forum.proxmox.com/threads/pcie-passthrough-of-asmedia-1166-sata-controller.137838/), [2](https://forum.proxmox.com/threads/prevent-a-sata-controller-to-be-loaded-by-ahci.136983/#post-608815), [3](https://forum.proxmox.com/threads/pci-gpu-passthrough-on-proxmox-ve-8-installation-and-configuration.130218/)

## Network stack LXC
If Traefik is your reverse proxy, maintain its log files (`traefik.log` and `access.log`) because they can grow substantially. Install `logrotate` and create `/etc/logrotate.d/traefik`:

```
REPLACE_WITH_PATH_TO_TRAEFIK_LOGS/*.log {
  size 5M
  daily
  rotate 14
  missingok
  notifempty
  compress
  postrotate
    docker kill --signal="USR1" REPLACE_WITH_TRAEFIK_CONTAINER_NAME
  endscript
}
```

Replace `REPLACE_WITH_PATH_TO_TRAEFIK_LOGS` and `REPLACE_WITH_TRAEFIK_CONTAINER_NAME`. Traefik rereads its log files on `USR1` without a restart; adjust the signal/container name if you use a different setup.

## TvHeadend

Running inside a LXC based on debian 12. 
To install TVHeadend run the following:
```
apt update
apt upgrade -y
apt install curl -y
bash -c "$(wget -qLO - https://dl.cloudsmith.io/public/tvheadend/tvheadend/setup.deb.sh)"
apt update  
apt install tvheadend -y
```
While fetching muxes, it may get stuck at ~30%. In that case, find the process:

```bash
ps aux | grep tvheadend
```

Note its PID and command line, stop that process, and start it again with the same command line captured above.

In order to use the USB TV Tuner, a few changes need to be done to the .conf file located on the **host**.
Edit the file located at ```/etc/pve/lxc/ContainerID.conf``` where ```ContainerID``` is the ID of the TvHeadend LXC.

Add the following lines:
```
lxc.cgroup2.devices.allow: c 212:* rwm
lxc.mount.entry: /dev/dvb dev/dvb none bind,optional,create=dir
lxc.hook.pre-start: sh -c "/bin/chown 100000:100044 -R /dev/dvb"
```
For more details see [this Proxmox thread](https://forum.proxmox.com/threads/pass-usb-device-to-lxc.124205).

## Ubuntu Server

Ubuntu Server VM running all Docker containers.

### Portainer update

To update Portainer run:

```bash
curl -fsSL https://raw.githubusercontent.com/sherbibv/proxmox-setup/main/portainer/update-portainer.sh | sudo bash -s -- TAG_TO_PULL
```

Replace `TAG_TO_PULL` with the desired version, or omit it to use `latest`. The script pulls the new image before replacing the existing container and attempts to roll back to the previous image if the new container fails to start. Portainer requires mounting `/var/run/docker.sock`, which is effectively root access to the Docker host; protect the Portainer UI and credentials accordingly.

### MergerFS

Install prerequisites (`curl` and `jq`) and then install the latest matching release:

```bash
sudo apt-get install -y curl jq
tmpdir="$(mktemp -d)"
url="$(curl -fsSL https://api.github.com/repos/trapexit/mergerfs/releases/latest \
  | jq -r '.assets[] | select(.name | test("jammy_amd64\\.deb$")) | .browser_download_url' \
  | head -n 1)"
test -n "$url"
curl -fL -o "$tmpdir/mergerfs.deb" "$url"
sudo dpkg -i "$tmpdir/mergerfs.deb"
rm -rf "$tmpdir"
```

Adjust the `jammy_amd64` asset pattern for your distribution and architecture (verify the release assets first).


### Drives configuration

The drives were mounted using fstab. MergerFS merges the two 6 TB drives that were passed through and mounted inside the guest VM.

If you use `allow_other` in the MergerFS options, ensure `user_allow_other` is enabled in `/etc/fuse.conf` (uncomment it). Test fstab changes with `mount -a` before rebooting.

fstab snippet:

```
# 6Tb media drive
UUID=5dc2532a-80a6-483e-a679-f092caebe7b5 /mnt/hdd1 ext4 defaults 0 0

# 6Tb media drive
UUID=9e301c01-633a-4595-bdd8-6fc27a66404b /mnt/hdd2 ext4 defaults 0 0

# MergerFS media pool
/mnt/hdd1:/mnt/hdd2 /mnt/pool fuse.mergerfs category.create=mfs,cache.files=full,use_ino,nonempty,defaults,allow_other,nofail,minfreespace=20G,moveonenospc=true,fsname=mergerfsPool 0 0
```

### SMB drive configuration
The drives are mounted using fstab. In this example, the SMB server is at `10.69.0.16` and exposes a share named `mediaPool`.
If not installed, install cifs-utils: `sudo apt-get install -y cifs-utils`.

fstab snippet:

```
# SMB mergerfs media share
//10.69.0.16/mediaPool /mnt/cifs/media cifs vers=3.0,gid=1000,uid=1000,iocharset=utf8,credentials=/etc/smbcred,nofail,_netdev 0 0
```

This share requires a credentials file. Create `/etc/smbcred` (root-owned, mode `600`) with the following contents:

```
username=USER_GOES_HERE
password=PASS_GOES_HERE
```

Set the permissions: `sudo chown root:root /etc/smbcred && sudo chmod 600 /etc/smbcred`.

### DAS enclosure SMART data fix ###
If the USB DAS enclosure is not detected by smartctl, some additional steps are required. First we need to see what the ID of the unknown bridge. This can be seen when running ```smartctl -x /dev/sdX``` (replace X with drive letter). The output should look like this:
```
$ smartctl -x /dev/sdb
smartctl 7.2 2020-12-30 r5155 [aarch64-linux-6.1.21-v8+] (local build)
Copyright (C) 2002-20, Bruce Allen, Christian Franke, www.smartmontools.org

/dev/sdb: Unknown USB bridge [0x5432:0x235c (0x100)]
Please specify device type with the -d option.

Use smartctl -h to get a usage summary
```

This shows us that ```0x5432:0x235c``` is the ID of our unknown USB bridge.

With this ID create a new driverdb header file in /etc dir like so: ```nano /etc/smart_drivedb.h``` and add the following:

```
{ "USB: TERRAMASTER D4-320 4-Bay Enclosure",
  "0x5432:0x235c",
  "",
  "",
  "-d sat"
}
```

The USB name is not important; the critical part is the device type specified with `-d`.
This workaround is required as long as the USB DAS is not included in the smartmontools database.

### Expanding root drive
Back up or snapshot the VM before resizing partitions. To expand the Ubuntu VM root drive:

Locate the root partition with `lsblk` (in this example it was `sda3`).
After resizing the VM disk from the Proxmox VE GUI and rebooting, run `cfdisk` and use **Resize** to expand the root partition into the available free space.

Resize the partition: `sudo pvresize /dev/sda3`.

Find the Logical Volume (LV) path with `sudo lvdisplay` and note the LV Path.

Extend the logical volume: `sudo lvextend -l +100%FREE /dev/ubuntu-vg/ubuntu-lv`.

Finally, resize the filesystem: `sudo resize2fs /dev/mapper/ubuntu--vg-ubuntu--lv`.


### iGPU passthrough
First, check supported IOMMU and enable it. On the Proxmox VE host, edit `/etc/kernel/cmdline` (or GRUB's `GRUB_CMDLINE_LINUX_DEFAULT`) to include:

```
root=ZFS=rpool/ROOT/pve-1 boot=zfs intel_iommu=on iommu=pt
```

The `i915.enable_gvt=1` option is only needed for legacy GVT-g mediated passthrough; it may be unavailable or deprecated on newer kernels/GPUs. Use only what your hardware/kernel supports.

Load the following modules in `/etc/modules` (omit modules that do not exist on your kernel; `vfio_virqfd` is not present on newer kernels):

```
kvmgt
vfio_pci
vfio_virqfd
vfio
vfio_iommu_type1
vfio-mdev
i915
```

Before rebooting, update initramfs:

```bash
update-initramfs -u -k all
```

After reboot, check that IOMMU is enabled:

```bash
dmesg | grep -e DMAR -e IOMMU
```

Look for `DMAR: IOMMU enabled` and `DMAR: Intel(R) Virtualization Technology for Directed I/O`.

Enable unsafe interrupts only if your platform requires it (this weakens IOMMU isolation; prefer not to set it if passthrough works without it):

```bash
echo "options vfio_iommu_type1 allow_unsafe_interrupts=1" | sudo tee /etc/modprobe.d/iommu.conf
```

Check that the device has a separate IOMMU group:

```bash
lspci -nnk | grep -i Intel
```

Note the VGA/display controller ID.
Verify that the iGPU is the only device in its IOMMU group:

```bash
find /sys/kernel/iommu_groups/ -type l
```

After a reboot, check the supported mediated device types (in this example the iGPU is `0000:00:02.0`):

```bash
ls "/sys/bus/pci/devices/0000:00:02.0/mdev_supported_types"
```

To pass the iGPU to the VM, first stop the VM.
Create a new Resource Mapping (`Datacenter` → `Resource Mappings` → `PCIE Device`), tick **Use with Mediated Devices**, and select the iGPU from the list.
Go to the VM → `Hardware` → `Add` → `PCIE Device` → `Mapped Devices`, select the iGPU resource mapping, choose MDev Type `i915-GVTg_V5_4`, and do **not** tick **Primary GPU**.

Start the VM and validate the iGPU passthrough by running `lspci -nnk` and checking that the device is detected and using the `i915` driver.

Optionally, install `intel-gpu-tools` and `vainfo` to monitor the Intel iGPU with `sudo intel_gpu_top`.


### GPU passthrough

First check which kernel drivers are in use for the GPU on the Proxmox VE host:

```bash
lspci -v
```

Check `kernel driver in use`; if it is anything other than `vfio-pci`, continue with the setup below.

Instruct the kernel to load the `vfio-pci` module by adding `vfio-pci` to `/etc/modules-load.d/vfio-pci.conf`:

```
vfio-pci
```

Find the GPU device IDs:

```bash
lspci -nn | grep -i nvidia
```

The IDs are at the end of each line. There should be two devices: the VGA compatible controller and its audio device. Note both IDs.

Example:

```
01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GA106 [GeForce RTX 3060 Lite Hash Rate] [10de:2504] (rev a1)
01:00.1 Audio device [0403]: NVIDIA Corporation GA106 High Definition Audio Controller [10de:228e] (rev a1)
```

Put the `vfio-pci` options in `/etc/modprobe.d/vfio.conf` (replace the IDs with your own):

```
options vfio-pci ids=10de:2504,10de:228e
```

Next, enable IOMMU groups. On the Proxmox VE host, edit `/etc/kernel/cmdline` (or GRUB's `GRUB_CMDLINE_LINUX_DEFAULT`) to include:

```
root=ZFS=rpool/ROOT/pve-1 boot=zfs intel_iommu=on iommu=pt
```

Intel VT-d and IOMMU must also be enabled in BIOS. For AMD, use the equivalent `amd_iommu=on iommu=pt` options.

Finally, run `update-initramfs -u -k all` and reboot.

After reboot, verify the GPU is using the correct kernel driver with `lspci -v`; `kernel driver in use` should be `vfio-pci`.
Check that the devices are in the same IOMMU group with `find /sys/kernel/iommu_groups/ -type l`:

```
/sys/kernel/iommu_groups/2/devices/0000:00:01.0
/sys/kernel/iommu_groups/2/devices/0000:01:00.0
/sys/kernel/iommu_groups/2/devices/0000:01:00.1
```

The host is now ready. Pass the GPU to the VM:
Go to the VM → `Hardware` → `Add` → `PCIE Device` → `Raw device`, select the GPU, enable **All functions**, and leave **Primary GPU** unchecked.

Next, install the Nvidia drivers in the VM. First confirm the GPU is visible with `lspci -v` and check `kernel driver in use`; it may be `nouveau` until Nvidia drivers are installed. Blacklist `nouveau` in `/etc/modprobe.d/blacklist-nvidia-nouveau.conf`:

```
blacklist nouveau
options nouveau modeset=0
```

Run `update-initramfs -u` and reboot. After the VM boots, install an Nvidia driver branch supported by your GPU (the version below is an example; check the current supported branch for your hardware) and reboot:

```bash
sudo apt-get update
sudo apt-get install -y nvidia-headless-550-server nvidia-utils-550-server libnvidia-encode-550-server libnvidia-decode-550-server
```

After the VM boots, use `nvidia-smi` to view GPU statistics. Install `nvidia-container-toolkit` if containers need GPU access. `sudo nvidia-smi -pm ENABLED` and `nvidia-persistenced` can help lower GPU power draw.

To remove the drivers: `sudo apt purge 'nvidia*' 'libnvidia*'` (verify the package list before confirming).

## VS Server

Installation is done using scripts provided by tteck [here](https://tteck.github.io/Proxmox/).

### Update

Update code-server with:

```bash
curl -fsSL https://raw.githubusercontent.com/sherbibv/proxmox-setup/main/vs-server/update.sh | bash
```

The script installs the latest `code-server` package for your architecture using `sudo` for installation and systemd changes. Reboot if the package or service requires it.

### PBS exclusion

To exclude directories from PBS, see [the PBS backup client documentation](https://pbs.proxmox.com/docs/backup-client.html#excluding-files-directories-from-a-backup).
Create a `.pxarexclude` file near the directory you want to exclude and add the paths to exclude:

```
/models/*
/ollama/models/*
```

# Proxmox Backup Server setup

After reinstalling, run the post-install scripts provided by tteck [here](https://tteck.github.io/Proxmox/).

### Install Powertop

Follow the steps in [Powertop](#powertop) above and adapt them as needed.

### Mount old backup datastore drive

Mount the previous backup datastore drive at the same location as before (for example `/mnt/datastore/s920-share`).

The mount can be done by editing `/etc/fstab` or by adding a systemd mount unit under `/etc/systemd/system`.
If the initial directory was created using the PBS GUI, the mount is managed by a systemd service.

Create a unit named `mnt-datastore-s920\x2dshare.mount` with the following contents:

```
[Install]
WantedBy=multi-user.target

[Mount]
Options=defaults
Type=ext4
What=/dev/disk/by-uuid/97b995db-ec8c-4eaa-84be-7d04c1bc3c53
Where=/mnt/datastore/s920-share

[Unit]
Description=Mount datastore 's920-share' under '/mnt/datastore/s920-share'
```

The drive UUID can be found with `ls -l /dev/disk/by-uuid/`; replace the example UUID and datastore name with your own.

### Restore datastore config

Initialize the datastore in `/etc/proxmox-backup/datastore.cfg`:

```
datastore: s920-share
        gc-schedule 09:00
        path /mnt/datastore/s920-share
```

The other files can also be restored if needed; they contain configuration for GC, verify jobs, prunes, and so on.

### Cloud backup

To follow the 3-2-1 backup strategy, upload PBS backups to a cloud provider. This example uses `rclone` with Backblaze B2.

Install rclone and fuse3:

```bash
sudo apt-get install -y rclone fuse3
```

Configure rclone to connect to Backblaze B2 and give the connection a name (for example `bz2-pbs-nitro`):

```bash
rclone config
```

After configuration, create a bucket if it does not already exist. Bucket versioning settings interact with `rclone sync --b2-hard-delete`: `sync` deletes destination files missing from the source, and `--b2-hard-delete` also removes non-current versions. Use this only if the bucket is dedicated to mirroring PBS and you have independent backups; test with `--dry-run` first.

```bash
rclone mkdir UNIQUE_CONNECTION_NAME:UNIQUE_BUCKET_NAME
```

Replace `UNIQUE_CONNECTION_NAME` and `UNIQUE_BUCKET_NAME` with your values, for example:

```bash
rclone mkdir bz2-pbs-nitro:pbs-nitro
```

Sync `/mnt/datastore` from the PBS machine to the bucket with a systemd service and timer under `/etc/systemd/system`.

Create `/etc/systemd/system/rclone-sync.service`:

```
[Unit]
Description=Rclone Backup Sync Service
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/rclone sync -v --b2-hard-delete -P /mnt/datastore bz2-pbs-nitro:pbs-nitro
```

Replace `bz2-pbs-nitro:pbs-nitro` with your connection and bucket. Consider using versioned/non-destructive copy instead of `--b2-hard-delete` if accidental source deletions must not propagate to the cloud.

Create `/etc/systemd/system/rclone-sync.timer`:

```
[Unit]
Description=Run Rclone Backup Sync weekly on Sunday at 9 AM

[Timer]
OnCalendar=Sun 09:00
Persistent=true

[Install]
WantedBy=timers.target
```

Adjust the schedule as needed, then enable the timer:

```bash
systemctl daemon-reload
systemctl enable --now rclone-sync.timer
```

When the timer fires, files will start appearing in the Backblaze bucket. Check the service logs with `journalctl -u rclone-sync.service` if the first sync fails.

# Router setup

TODO


