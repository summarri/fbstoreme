#!/bin/bash
# ebs-mount.sh — runs on EVERY boot via systemd before k3s starts.
# First boot: waits for Terraform to attach EBS volumes (up to 5 min),
#             formats if needed, mounts, writes fstab, creates dirs.
# Subsequent boots: volumes already formatted; just verifies mounts are present.
set -euo pipefail
exec > >(tee -a /var/log/ebs-mount.log | logger -t ebs-mount) 2>&1

DATA_DEV=/dev/nvme1n1        # 10 GB → /data (BoltDB + config)
USERFILES_DEV=/dev/nvme2n1   # 20 GB → /srv  (user files)
FLAG=/var/lib/ebs-initialized

# Wait up to 5 minutes for EBS volumes to be attached by Terraform.
for dev in $DATA_DEV $USERFILES_DEV; do
  echo "Waiting for $dev..."
  elapsed=0
  until [ -b "$dev" ]; do
    sleep 5
    elapsed=$((elapsed + 5))
    if [ $elapsed -ge 300 ]; then
      echo "ERROR: $dev not available after 300s. Check Terraform volume attachment."
      exit 1
    fi
  done
  echo "$dev ready."
done

# Format only if no filesystem exists (safe on existing volumes with data).
blkid $DATA_DEV | grep -q ext4     || mkfs.ext4 -F $DATA_DEV
blkid $USERFILES_DEV | grep -q ext4 || mkfs.ext4 -F $USERFILES_DEV

# Mount only if not already mounted (hibernation resume: already mounted via fstab).
mkdir -p /data /srv
mountpoint -q /data || mount $DATA_DEV /data
mountpoint -q /srv  || mount $USERFILES_DEV /srv

# Write fstab once on first boot only.
if [ ! -f "$FLAG" ]; then
  grep -v "$DATA_DEV\|$USERFILES_DEV\| /data \| /srv " /etc/fstab > /tmp/fstab.new 2>/dev/null || cp /etc/fstab /tmp/fstab.new
  echo "$DATA_DEV /data ext4 defaults,nofail 0 2" >> /tmp/fstab.new
  echo "$USERFILES_DEV /srv ext4 defaults,nofail 0 2" >> /tmp/fstab.new
  cp /tmp/fstab.new /etc/fstab
  touch $FLAG
fi

mkdir -p /data/filebrowser /srv/files
chmod 755 /data /srv
echo "EBS volumes ready."
