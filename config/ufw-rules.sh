#!/bin/bash
# Pare-feu de la VM Immich. Garder une session SSH ouverte pendant l'exécution.
set -euo pipefail
ufw default deny incoming
ufw default allow outgoing
ufw allow from 192.168.52.0/24 to any port 22 proto tcp
ufw allow from 192.168.52.0/24 to any port 2283 proto tcp
ufw allow from 10.8.0.0/24 to any port 2283 proto tcp
ufw allow 51820/udp
ufw enable
ufw status verbose
