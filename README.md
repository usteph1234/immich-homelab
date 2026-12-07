# Cloud photo privé avec Immich, dans une VM VMware, accessible via WireGuard

Documentation de mon projet homelab : héberger ma photothèque personnelle avec [Immich](https://immich.app), dans une machine virtuelle Debian sous VMware Workstation, accessible depuis mon téléphone grâce à un VPN WireGuard, avec sauvegarde sur disque externe.

> **Avertissement** : ce dépôt documente une installation personnelle. Les adresses, clés et noms de domaine ont été remplacés ou masqués. Vérifie toujours la [documentation officielle d'Immich](https://docs.immich.app) avant d'installer, car les fichiers et les options évoluent d'une version à l'autre.

## Structure du dépôt

```
immich-homelab/
├── README.md                          # cette documentation
├── .gitignore                         # empêche de publier clés et secrets
├── config/
│   ├── env.example                    # exemple de fichier .env d'Immich
│   ├── docker-wireguard-override.conf # Docker démarre après WireGuard
│   ├── jail.local                     # fail2ban (Debian 12)
│   ├── ufw-rules.sh                   # règles du pare-feu
│   └── wireguard/
│       ├── wg0.conf.example           # serveur WireGuard (exemple)
│       └── phone.conf.example         # client téléphone (exemple)
├── scripts/
│   ├── immich-backup.sh               # sauvegarde photos + base de données
│   └── immich-backup-manuel.sh        # monte le disque, sauvegarde, démonte
└── docs/
    └── images/                        # captures d'écran du README
```

> Dans cette documentation, la VM a l'adresse `192.168.1.122` et l'utilisateur est `tech22`. Les fichiers de `config/` sont des **exemples** : les clés WireGuard y sont des valeurs fictives.

## Sommaire

1. [Objectifs](#1-objectifs)
2. [Architecture](#2-architecture)
3. [Prérequis et dimensionnement](#3-prérequis-et-dimensionnement)
4. [Créer la VM dans VMware Workstation](#4-créer-la-vm-dans-vmware-workstation)
5. [Installer Debian](#5-installer-debian)
6. [Monter le disque de données](#6-monter-le-disque-de-données)
7. [Installer Docker](#7-installer-docker)
8. [Installer Immich](#8-installer-immich)
9. [Configurer le VPN WireGuard](#9-configurer-le-vpn-wireguard)
10. [Restreindre l'écoute d'Immich](#10-restreindre-lécoute-dimmich)
11. [Pare-feu et fail2ban](#11-pare-feu-et-fail2ban)
12. [Redirection de port sur la box](#12-redirection-de-port-sur-la-box)
13. [Configurer le téléphone](#13-configurer-le-téléphone)
14. [Sauvegardes](#14-sauvegardes)
15. [Mises à jour](#15-mises-à-jour)
16. [Problèmes rencontrés et solutions](#16-problèmes-rencontrés-et-solutions)
17. [Bonnes pratiques de sécurité](#17-bonnes-pratiques-de-sécurité)
18. [Liste des captures d'écran](#18-liste-des-captures-décran)

---

## 1. Objectifs

- Héberger mes photos et vidéos chez moi, sans dépendre d'un service cloud tiers.
- Sauvegarder automatiquement les photos de mon téléphone Samsung.
- Accéder au serveur depuis l'extérieur **sans exposer Immich sur Internet** (VPN WireGuard).
- Avoir une sauvegarde sur disque externe, lancée manuellement.
- Volume visé : environ 50 Go de photos au départ.

## 2. Architecture

```mermaid
flowchart LR
    T["Téléphone Samsung<br/>(app Immich + WireGuard)"] -->|"UDP 51820<br/>tunnel chiffré"| B["Box Internet<br/>redirection UDP 51820"]
    B --> V
    subgraph PC["PC hôte Windows (VMware Workstation)"]
        subgraph V["VM Debian"]
            W["WireGuard<br/>10.8.0.1"]
            D["Docker Compose<br/>Immich :2283"]
            W --> D
        end
        E[("Disque externe<br/>sauvegarde")]
    end
    V -.->|"script de sauvegarde"| E
```

| Élément | Détail |
|---|---|
| Hyperviseur | VMware Workstation |
| Système invité | Debian 12 (64 bits) |
| Application | Immich, via Docker Compose |
| VPN | WireGuard, réseau `10.8.0.0/24` |
| Accès | uniquement via le tunnel (ou le réseau local) |
| Sauvegarde | `rsync` + export PostgreSQL vers disque externe |

## 3. Prérequis et dimensionnement

| Ressource | Valeur |
|---|---|
| CPU | 4 vCPU (2 minimum) |
| RAM | 6 à 8 Go |
| Disque système | 80 Go |
| Disque de données (photos) | 100 Go, monté sur `/srv/immich` |
| Disque de sauvegarde | disque externe d'au moins 100 Go |
| Réseau VM | mode **Bridged** |

Pour 50 Go de photos, prévoir environ 60 Go avec les miniatures et vidéos transcodées (+10 à 20 %), plus de la marge.

Il faut aussi :
- une box avec redirection de ports et une IP publique (pas de CGNAT) ;
- un nom de domaine ou un DNS dynamique (DuckDNS, No-IP…) ;
- un PC hôte allumé en permanence.

## 4. Créer la VM dans VMware Workstation

1. Créer une VM Linux 64 bits : 4 vCPU, 6 à 8 Go de RAM.
2. Ajouter un **disque 1** pour le système, et un **disque 2** pour les photos.
3. Configurer la carte réseau en mode **Bridged**.
4. Réserver l'adresse IP de la VM dans la box (réservation DHCP par adresse MAC).

![Paramètres matériels de la VM](docs/images/01-vmware-parametres-vm.png)

> Si le disque de données doit être agrandi plus tard : éteindre la VM, supprimer les snapshots, puis **Settings > Hard Disk > Utilities > Expand**.

## 5. Installer Debian

Installer Debian avec l'ISO netinst. Choix importants :

- **Partitionnement** : disque système en ext4, avec un swap. Le disque de données reste vide pour l'instant.
- **Mot de passe root** : le laisser vide, afin que le premier utilisateur reçoive les droits `sudo`.
- **Logiciels** : ne cocher aucun environnement de bureau. Cocher uniquement **serveur SSH** et **utilitaires usuels du système**.

![Partitionnement Debian](docs/images/02-debian-partitionnement.png)

![Sélection des logiciels](docs/images/03-debian-selection-logiciels.png)

Après l'installation, mettre à jour le système et régler le fuseau horaire :

```bash
sudo apt update && sudo apt upgrade -y
sudo timedatectl set-timezone Europe/Paris
```

> Si `sudo` n'est pas disponible : `su -`, puis `apt install -y sudo` et `usermod -aG sudo <utilisateur>`, et se reconnecter.

## 6. Monter le disque de données

Identifier le disque vide :

```bash
lsblk
```

![lsblk avec les deux disques](docs/images/04-lsblk-deux-disques.png)

Formater (**attention : efface le disque**) et monter au démarrage :

```bash
sudo mkfs.ext4 -L immich /dev/sdb
sudo mkdir -p /srv/immich
sudo blkid /dev/sdb          # noter l'UUID
echo 'UUID=VOTRE-UUID /srv/immich ext4 defaults,nofail 0 2' | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
sudo mount -a
df -h /srv/immich
sudo mkdir -p /srv/immich/library
sudo chown -R $USER:$USER /srv/immich
```

![Disque monté sur /srv/immich](docs/images/05-df-srv-immich.png)

Redémarrer la VM et vérifier que le disque se remonte tout seul.

## 7. Installer Docker

Installation depuis le dépôt officiel de Docker pour Debian (vérifier la [page officielle](https://docs.docker.com/engine/install/debian/)) :

```bash
sudo apt update
sudo apt install -y ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker $USER
```

Se reconnecter, puis tester :

```bash
docker run --rm hello-world
docker compose version
```

![Docker et Compose fonctionnent](docs/images/06-docker-hello-world.png)

## 8. Installer Immich

```bash
mkdir -p ~/immich-app && cd ~/immich-app
wget -O docker-compose.yml https://github.com/immich-app/immich/releases/latest/download/docker-compose.yml
wget -O .env https://github.com/immich-app/immich/releases/latest/download/example.env
nano .env
```

Valeurs à modifier dans `.env` :

```ini
UPLOAD_LOCATION=/srv/immich/library
DB_DATA_LOCATION=./postgres
TZ=Europe/Paris
DB_PASSWORD=UnMotDePasseLongEtUnique   # lettres et chiffres uniquement
```

- La base de données reste sur le disque système (rapide), jamais sur un partage réseau.
- Les photos sont sur le disque de données.

Démarrer :

```bash
docker compose pull
docker compose up -d
docker compose ps
```

![Conteneurs Immich en fonctionnement](docs/images/07-docker-compose-ps.png)

Accéder à `http://IP-DE-LA-VM:2283`, créer le compte administrateur, puis suivre l'assistant.

![Interface web d'Immich](docs/images/08-immich-interface.png)

Dans l'administration, régler le quota de stockage de mon compte (50 Go).

## 9. Configurer le VPN WireGuard

Installation et génération des clés (sans copier-coller manuel, pour éviter les erreurs) :

```bash
sudo apt install -y wireguard qrencode

ENDPOINT="VOTRE-DOMAINE-OU-IP:51820"
sudo sh -c 'cd /etc/wireguard && umask 077 && wg genkey | tee server.key | wg pubkey > server.pub && wg genkey | tee phone.key | wg pubkey > phone.pub'
SERVER_KEY=$(sudo cat /etc/wireguard/server.key); SERVER_PUB=$(sudo cat /etc/wireguard/server.pub)
PHONE_KEY=$(sudo cat /etc/wireguard/phone.key);   PHONE_PUB=$(sudo cat /etc/wireguard/phone.pub)

sudo tee /etc/wireguard/wg0.conf >/dev/null <<EOF
[Interface]
Address = 10.8.0.1/24
ListenPort = 51820
PrivateKey = $SERVER_KEY

[Peer]
# Téléphone
PublicKey = $PHONE_PUB
AllowedIPs = 10.8.0.2/32
EOF

sudo tee /etc/wireguard/phone.conf >/dev/null <<EOF
[Interface]
PrivateKey = $PHONE_KEY
Address = 10.8.0.2/32

[Peer]
PublicKey = $SERVER_PUB
Endpoint = $ENDPOINT
AllowedIPs = 10.8.0.0/24
PersistentKeepalive = 25
EOF

sudo chmod 600 /etc/wireguard/wg0.conf /etc/wireguard/phone.conf
sudo systemctl enable --now wg-quick@wg0
sudo wg show
```

![Interface WireGuard active](docs/images/09-wg-show.png)

> `AllowedIPs = 10.8.0.0/24` côté téléphone : seul le trafic vers le serveur passe par le tunnel, le reste de la navigation n'est pas touché.

## 10. Restreindre l'écoute d'Immich

Docker publie ses ports en contournant UFW. Pour limiter l'accès, on modifie le mapping de ports dans `docker-compose.yml`, service `immich-server` :

```yaml
    ports:
      - '192.168.1.122:2283:2283'   # IP de la VM sur le réseau local
      - '10.8.0.1:2283:2283'        # IP du tunnel WireGuard
```

![Ports modifiés dans le fichier Compose](docs/images/10-compose-ports.png)

Docker doit démarrer **après** WireGuard, pour trouver l'adresse `10.8.0.1` :

```bash
sudo systemctl edit docker
```

```ini
[Unit]
After=wg-quick@wg0.service
Wants=wg-quick@wg0.service
```

```bash
sudo systemctl daemon-reload
cd ~/immich-app && docker compose up -d
sudo ss -tlnp | grep 2283
```

On doit voir deux écoutes (`192.168.1.122:2283` et `10.8.0.1:2283`), et aucune sur `0.0.0.0`.

![Ports d'écoute vérifiés](docs/images/11-ss-ports-2283.png)

## 11. Pare-feu et fail2ban

### UFW

```bash
sudo apt install -y ufw fail2ban
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow from 192.168.1.0/24 to any port 22 proto tcp
sudo ufw allow from 192.168.1.0/24 to any port 2283 proto tcp
sudo ufw allow from 10.8.0.0/24 to any port 2283 proto tcp
sudo ufw allow 51820/udp
sudo ufw enable
sudo ufw status verbose
```

![Règles UFW](docs/images/12-ufw-status.png)

> Garder une session SSH ouverte pendant l'activation, et tester une seconde connexion avant de la fermer.

### fail2ban (Debian 12)

Sur Debian 12, le fichier `/var/log/auth.log` n'existe pas par défaut : il faut dire à fail2ban de lire le journal `systemd`.

```bash
sudo tee /etc/fail2ban/jail.local >/dev/null <<'EOF'
[DEFAULT]
backend = systemd
bantime = 1h
findtime = 10m
maxretry = 5

[sshd]
enabled = true
port = ssh
EOF

sudo systemctl restart fail2ban
sudo fail2ban-client status sshd
```

![fail2ban actif](docs/images/13-fail2ban-status.png)

## 12. Redirection de port sur la box

Une seule règle sur la box :

| Champ | Valeur |
|---|---|
| Protocole | UDP |
| Port externe | 51820 |
| Équipement | la VM (IP réservée) |
| Port interne | **51820** |

![Règle de redirection de la box](docs/images/14-box-redirection-udp.png)

Penser à :
- réserver l'IP de la VM (DHCP statique) ;
- configurer un DNS dynamique qui suit l'IP publique ;
- vérifier l'absence de CGNAT (l'IP WAN de la box doit être identique à celle vue depuis un site comme ifconfig.me).

## 13. Configurer le téléphone

1. Installer l'application **WireGuard** (Play Store).
2. Afficher le QR code dans la VM, puis le scanner depuis l'application :

   ```bash
   sudo qrencode -t ansiutf8 < /etc/wireguard/phone.conf
   ```

3. **Couper le Wi-Fi** et activer le tunnel.
4. Installer l'application **Immich**, et saisir l'adresse du serveur : `http://10.8.0.1:2283`.
5. Activer la sauvegarde automatique et choisir les albums.
6. Dans Android, désactiver l'optimisation de la batterie pour WireGuard et Immich, et activer le VPN permanent pour WireGuard.

![Tunnel WireGuard actif sur le téléphone](docs/images/15-telephone-wireguard.png)

![Application Immich connectée](docs/images/16-telephone-immich.png)

Vérification côté serveur : `sudo wg show` doit afficher un `latest handshake` récent.

![Handshake WireGuard](docs/images/17-wg-handshake.png)

## 14. Sauvegardes

Stratégie : disque externe connecté à la VM, avec une sauvegarde **manuelle** à intervalle choisi (par exemple une fois par mois, et avant chaque mise à jour d'Immich).

### Préparer le disque

Connecter le disque à la VM (VMware : **VM > Removable Devices > Connect**), puis le formater en ext4 (**efface le disque**) :

```bash
lsblk
sudo mkfs.ext4 -L backup /dev/sdc
sudo mkdir -p /mnt/backup
sudo blkid /dev/sdc
echo 'UUID=VOTRE-UUID /mnt/backup ext4 defaults,nofail 0 2' | sudo tee -a /etc/fstab
sudo systemctl daemon-reload
```

### Script de sauvegarde

`/usr/local/bin/immich-backup.sh` :

```bash
#!/bin/bash
set -euo pipefail

DEST=/mnt/backup/immich
DATE=$(date +%F)
APP=/home/tech22/immich-app   # adapter au nom d'utilisateur

if ! mountpoint -q /mnt/backup; then
  echo "$(date) : /mnt/backup n'est pas monté, sauvegarde annulée" >&2
  exit 1
fi

mkdir -p "$DEST/db" "$DEST/library" "$DEST/config" "$DEST/deleted"

# 1. Base de données
docker exec -t immich_postgres pg_dumpall --clean --if-exists --username=postgres | gzip > "$DEST/db/immich-db-$DATE.sql.gz"

# 2. Photos (les fichiers supprimés sont gardés 30 jours)
rsync -a --delete --backup --backup-dir="$DEST/deleted/$DATE" /srv/immich/library/ "$DEST/library/"

# 3. Configuration
cp "$APP/docker-compose.yml" "$APP/.env" "$DEST/config/"

# 4. Nettoyage
find "$DEST/db" -name 'immich-db-*.sql.gz' -mtime +14 -delete
find "$DEST/deleted" -mindepth 1 -maxdepth 1 -mtime +30 -exec rm -rf {} +

echo "$(date) : sauvegarde terminée"
```

### Script de lancement manuel

`/usr/local/bin/immich-backup-manuel.sh` : monte le disque, sauvegarde, puis démonte proprement.

```bash
#!/bin/bash
set -euo pipefail

if ! mountpoint -q /mnt/backup; then
  mount /mnt/backup || { echo "Disque introuvable : le connecter à la VM (VMware : VM > Removable Devices)." >&2; exit 1; }
fi

/usr/local/bin/immich-backup.sh

sync
umount /mnt/backup
echo "Sauvegarde terminée. Tu peux déconnecter le disque."
```

```bash
sudo chmod +x /usr/local/bin/immich-backup.sh /usr/local/bin/immich-backup-manuel.sh
sudo /usr/local/bin/immich-backup-manuel.sh
```

![Exécution du script de sauvegarde](docs/images/18-sauvegarde-script.png)

### Contrôler la sauvegarde

```bash
sudo mount /mnt/backup
sudo ls -lh /mnt/backup/immich/db
sudo du -sh /mnt/backup/immich/library
sudo umount /mnt/backup
```

> Une sauvegarde jamais testée n'est pas une sauvegarde : tester une restauration sur une VM de test de temps en temps.

## 15. Mises à jour

À chaque mise à jour d'Immich :

1. Lire les notes de version (changements incompatibles éventuels) sur la page des *releases* GitHub d'Immich.
2. Lancer une sauvegarde (section 14).
3. Éteindre la VM proprement, faire un snapshot VMware, puis la rallumer.
4. Mettre à jour :

   ```bash
   cd ~/immich-app
   docker compose pull
   docker compose up -d
   docker compose logs --tail 50
   ```

5. Vérifier l'interface web et l'envoi d'une photo test depuis le téléphone.
6. Supprimer le snapshot et nettoyer : `docker image prune -f`.

Mises à jour du système, une fois par mois : `sudo apt update && sudo apt upgrade -y`.

## 16. Problèmes rencontrés et solutions

| Problème | Cause | Solution |
|---|---|---|
| `wg-quick@wg0` échoue au démarrage | Chevrons `<` `>` laissés autour des clés dans `wg0.conf` | Retirer les chevrons, ou générer le fichier avec le bloc de commandes de la section 9 |
| Lignes du fichier Compose collées dans le terminal : « commande introuvable » | Les lignes YAML doivent être écrites dans le fichier, pas exécutées | Modifier le fichier avec `sed` ou `nano` |
| `fail2ban` ne démarre pas (« Have not found any log file ») | Pas de `/var/log/auth.log` sous Debian 12 | `backend = systemd` dans `jail.local` |
| La redirection de la box ne fonctionne pas | Port interne laissé à 80 | Mettre le port interne à **51820** |
| Le disque de données était trop petit | Disque virtuel créé à 50 Go | Agrandir dans VMware (Expand) avant de le formater |
| Mot de passe en clair visible dans une capture | Clés affichées avec `cat` | Régénérer les clés, et masquer les clés dans les captures |

## 17. Bonnes pratiques de sécurité

- **Ne jamais publier** de clés WireGuard (`*.key`), de fichiers `.env`, de mots de passe, ni de QR codes. Cette documentation utilise des valeurs d'exemple.
- Seul le port **UDP 51820** est ouvert sur la box. Ne pas ouvrir 2283 ni SSH.
- SSH n'est accessible que depuis le réseau local.
- Immich n'écoute que sur l'IP locale et sur l'IP du tunnel.
- Mot de passe fort sur le compte Immich, et sur la base de données.
- Sauvegarde hors de la VM, testée régulièrement.
- Garder le système, Docker et Immich à jour.
- Envisager l'authentification SSH par clé, et la désactivation du mot de passe.

## 18. Liste des captures d'écran

Les images vont dans `docs/images/`, avec ces noms. Deux captures sont déjà fournies (statut « Fournie »), les autres sont à ajouter. **Avant de publier, masquer** les clés, les adresses MAC, l'IP publique et le nom de domaine.

| Fichier | Contenu attendu | Statut |
|---|---|---|
| `01-vmware-parametres-vm.png` | Paramètres matériels de la VM dans VMware | À ajouter |
| `02-debian-partitionnement.png` | Écran de partitionnement de l'installateur Debian | À ajouter |
| `03-debian-selection-logiciels.png` | Sélection des logiciels (serveur SSH, utilitaires) | À ajouter |
| `04-lsblk-deux-disques.png` | Sortie de `lsblk` avec les deux disques | À ajouter |
| `05-df-srv-immich.png` | Sortie de `df -h /srv/immich` | À ajouter |
| `06-docker-hello-world.png` | `hello-world` et `docker compose version` | À ajouter |
| `07-docker-compose-ps.png` | `docker compose ps` avec les conteneurs en `healthy` | À ajouter |
| `08-immich-interface.png` | Interface web d'Immich dans le navigateur | Fournie |
| `09-wg-show.png` | `sudo wg show` (clés masquées) | À ajouter |
| `10-compose-ports.png` | Lignes `ports:` modifiées dans `docker-compose.yml` | À ajouter |
| `11-ss-ports-2283.png` | `ss -tlnp \| grep 2283` | À ajouter |
| `12-ufw-status.png` | `sudo ufw status verbose` | À ajouter |
| `13-fail2ban-status.png` | `sudo fail2ban-client status sshd` | À ajouter |
| `14-box-redirection-udp.png` | Règle de redirection UDP 51820 de la box | Fournie |
| `15-telephone-wireguard.png` | Tunnel WireGuard actif sur le téléphone | À ajouter |
| `16-telephone-immich.png` | Application Immich connectée au serveur | À ajouter |
| `17-wg-handshake.png` | `sudo wg show` avec un `latest handshake` récent | À ajouter |
| `18-sauvegarde-script.png` | Exécution du script de sauvegarde | À ajouter |

## Licence et crédits

- [Immich](https://immich.app) : projet open source sous licence AGPL-3.0.
- [WireGuard](https://www.wireguard.com), [Docker](https://www.docker.com), [Debian](https://www.debian.org).

Documentation rédigée pour mon usage personnel, sans garantie. À adapter à ton environnement.
