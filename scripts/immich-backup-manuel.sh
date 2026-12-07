#!/bin/bash
# Monte le disque externe, lance la sauvegarde, puis le démonte proprement
set -euo pipefail

if ! mountpoint -q /mnt/backup; then
  mount /mnt/backup || { echo "Disque introuvable : le connecter à la VM (VMware : VM > Removable Devices)." >&2; exit 1; }
fi

/usr/local/bin/immich-backup.sh

sync
umount /mnt/backup
echo "Sauvegarde terminée. Tu peux déconnecter le disque."
