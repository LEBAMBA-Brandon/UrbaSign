#!/usr/bin/env bash
# =============================================================================
# Installation initiale de l'API UrbaSign sur un VPS Ubuntu 22.04 / 24.04.
# À lancer UNE SEULE FOIS, en root, depuis le VPS :
#
#   DOMAINE=api.77-216-241-18.sslip.io EMAIL=vous@exemple.com bash setup-vps.sh
#
# Ce que fait le script :
#   1. installe Nginx, PHP-FPM (>= 8.4), PostgreSQL, Composer et Certbot ;
#   2. crée la base PostgreSQL et son utilisateur (mot de passe aléatoire) ;
#   3. clone la branche api-laravel dans /var/www/urbasign ;
#   4. prépare le .env de production, migre la base, crée le lien storage ;
#   5. configure Nginx et le certificat HTTPS Let's Encrypt ;
#   6. crée l'utilisateur "deploy" utilisé par GitHub Actions.
#
# Le script peut être relancé : chaque étape vérifie si elle est déjà faite.
# =============================================================================
set -euo pipefail

DOMAINE="${DOMAINE:?Définir DOMAINE, ex : DOMAINE=api.77-216-241-18.sslip.io}"
EMAIL="${EMAIL:?Définir EMAIL, adresse des alertes du certificat HTTPS}"
DEPOT="${DEPOT:-https://github.com/LEBAMBA-Brandon/UrbaSign.git}"
BRANCHE="${BRANCHE:-api-laravel}"
DOSSIER="/var/www/urbasign"
BDD_NOM="db_urbasign"
BDD_UTILISATEUR="urbasign"
UTILISATEUR_DEPLOY="deploy"

etape() { printf '\n\033[1;34m==> %s\033[0m\n' "$1"; }

[[ $EUID -eq 0 ]] || { echo "Lancer ce script en root (sudo -E bash setup-vps.sh)."; exit 1; }

# -----------------------------------------------------------------------------
etape "1/6 Paquets système (Nginx, PHP >= 8.4, PostgreSQL, Certbot)"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y software-properties-common ca-certificates curl git unzip ufw

# Version de PHP proposée par Ubuntu (ex : "8.4" ou "8.5").
version_php_ubuntu() {
  apt-cache policy php-fpm | awk '/Candidate:/ {print $2}' | sed -E 's/^[0-9]+://; s/^([0-9]+\.[0-9]+).*/\1/'
}
PHP_VERSION="$(version_php_ubuntu)"
# Le projet exige PHP >= 8.4 : si Ubuntu propose plus ancien, on passe par le PPA.
if [[ -z $PHP_VERSION ]] || dpkg --compare-versions "$PHP_VERSION" lt 8.4; then
  add-apt-repository -y ppa:ondrej/php
  apt-get update -y
  PHP_VERSION="8.4"
fi
echo "PHP utilisé : $PHP_VERSION"

apt-get install -y nginx postgresql certbot python3-certbot-nginx \
  "php$PHP_VERSION-fpm" "php$PHP_VERSION-cli" "php$PHP_VERSION-pgsql" \
  "php$PHP_VERSION-mbstring" "php$PHP_VERSION-xml" "php$PHP_VERSION-curl" \
  "php$PHP_VERSION-zip" "php$PHP_VERSION-bcmath" "php$PHP_VERSION-intl" "php$PHP_VERSION-gd"

if ! command -v composer >/dev/null; then
  curl -fsSL https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer
fi

# Limites d'envoi PHP alignées sur Nginx (10 Mo).
INI="/etc/php/$PHP_VERSION/fpm/conf.d/99-urbasign.ini"
cat > "$INI" <<'EOF'
upload_max_filesize = 10M
post_max_size = 12M
memory_limit = 256M
expose_php = Off
EOF

# Pare-feu : SSH + HTTP + HTTPS uniquement.
ufw allow OpenSSH >/dev/null
ufw allow 'Nginx Full' >/dev/null
ufw --force enable >/dev/null

# -----------------------------------------------------------------------------
etape "2/6 Base PostgreSQL"
FICHIER_MDP=/root/.urbasign_db_password
if [[ ! -f $FICHIER_MDP ]]; then
  openssl rand -hex 24 > "$FICHIER_MDP"
  chmod 600 "$FICHIER_MDP"
fi
BDD_MDP="$(cat "$FICHIER_MDP")"

sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$BDD_UTILISATEUR'" | grep -q 1 \
  || sudo -u postgres psql -c "CREATE ROLE $BDD_UTILISATEUR LOGIN PASSWORD '$BDD_MDP';"
sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='$BDD_NOM'" | grep -q 1 \
  || sudo -u postgres psql -c "CREATE DATABASE $BDD_NOM OWNER $BDD_UTILISATEUR;"

# -----------------------------------------------------------------------------
etape "3/6 Utilisateur de déploiement et code source"
id "$UTILISATEUR_DEPLOY" >/dev/null 2>&1 || adduser --disabled-password --gecos "" "$UTILISATEUR_DEPLOY"
usermod -aG www-data "$UTILISATEUR_DEPLOY"
install -d -m 700 -o "$UTILISATEUR_DEPLOY" -g "$UTILISATEUR_DEPLOY" "/home/$UTILISATEUR_DEPLOY/.ssh"
touch "/home/$UTILISATEUR_DEPLOY/.ssh/authorized_keys"
chown "$UTILISATEUR_DEPLOY:$UTILISATEUR_DEPLOY" "/home/$UTILISATEUR_DEPLOY/.ssh/authorized_keys"
chmod 600 "/home/$UTILISATEUR_DEPLOY/.ssh/authorized_keys"

# Le déploiement automatique a seulement le droit de recharger PHP-FPM.
echo "$UTILISATEUR_DEPLOY ALL=(root) NOPASSWD: /usr/bin/systemctl reload php$PHP_VERSION-fpm" \
  > /etc/sudoers.d/urbasign-deploy
chmod 440 /etc/sudoers.d/urbasign-deploy

if [[ ! -d $DOSSIER/.git ]]; then
  install -d -o "$UTILISATEUR_DEPLOY" -g www-data "$DOSSIER"
  sudo -u "$UTILISATEUR_DEPLOY" git clone --branch "$BRANCHE" "$DEPOT" "$DOSSIER"
else
  # Script relancé : on récupère la dernière version du code (et de deploy/).
  sudo -u "$UTILISATEUR_DEPLOY" git -C "$DOSSIER" fetch --prune origin "$BRANCHE"
  sudo -u "$UTILISATEUR_DEPLOY" git -C "$DOSSIER" reset --hard "origin/$BRANCHE"
fi

# -----------------------------------------------------------------------------
etape "4/6 Configuration Laravel (.env, migrations, storage:link)"
cd "$DOSSIER"
if [[ ! -f .env ]]; then
  cp .env.example .env
  # Valeurs de production (sed avec "|" car les URL contiennent des "/").
  sed -i \
    -e "s|^APP_ENV=.*|APP_ENV=production|" \
    -e "s|^APP_DEBUG=.*|APP_DEBUG=false|" \
    -e "s|^APP_URL=.*|APP_URL=https://$DOMAINE|" \
    -e "s|^APP_LOCALE=.*|APP_LOCALE=fr|" \
    -e "s|^LOG_LEVEL=.*|LOG_LEVEL=warning|" \
    -e "s|^FILESYSTEM_DISK=.*|FILESYSTEM_DISK=public|" \
    -e "s|^DB_CONNECTION=.*|DB_CONNECTION=pgsql|" \
    -e "s|^# *DB_HOST=.*|DB_HOST=127.0.0.1|" \
    -e "s|^# *DB_PORT=.*|DB_PORT=5432|" \
    -e "s|^# *DB_DATABASE=.*|DB_DATABASE=$BDD_NOM|" \
    -e "s|^# *DB_USERNAME=.*|DB_USERNAME=$BDD_UTILISATEUR|" \
    -e "s|^# *DB_PASSWORD=.*|DB_PASSWORD=$BDD_MDP|" \
    .env
  grep -q '^SANCTUM_EXPIRATION=' .env || echo 'SANCTUM_EXPIRATION=10080' >> .env
  chown "$UTILISATEUR_DEPLOY:www-data" .env
  chmod 640 .env
fi

# Dossiers en écriture pour PHP-FPM (www-data) et pour l'utilisateur deploy.
chown -R "$UTILISATEUR_DEPLOY:www-data" storage bootstrap/cache
find storage bootstrap/cache -type d -exec chmod 2775 {} \;
find storage bootstrap/cache -type f -exec chmod 664 {} \;

sudo -u "$UTILISATEUR_DEPLOY" composer install --no-dev --optimize-autoloader --no-interaction
grep -q '^APP_KEY=base64:' .env || sudo -u "$UTILISATEUR_DEPLOY" php artisan key:generate --force
sudo -u "$UTILISATEUR_DEPLOY" php artisan migrate --force
sudo -u "$UTILISATEUR_DEPLOY" php artisan storage:link --force
sudo -u "$UTILISATEUR_DEPLOY" php artisan optimize

# -----------------------------------------------------------------------------
remplacer() { sed -e "s|__DOMAINE__|$DOMAINE|g" -e "s|__PHP_VERSION__|$PHP_VERSION|g" "$1"; }
systemctl restart "php$PHP_VERSION-fpm"

if systemctl is-active --quiet caddy; then
  # Caddy occupe déjà les ports 80/443 (autres sites) : on lui ajoute l'API
  # dans un fichier séparé, sans modifier les sites existants.
  etape "5/6 Caddy + HTTPS (Caddy déjà présent sur le serveur)"
  systemctl disable --now nginx 2>/dev/null || true
  # Caddy doit pouvoir lire le socket PHP-FPM (groupe www-data).
  usermod -aG www-data caddy
  install -d /etc/caddy/sites
  remplacer "$DOSSIER/deploy/caddy-urbasign.caddy" > /etc/caddy/sites/urbasign.caddy
  grep -qF 'import /etc/caddy/sites/*.caddy' /etc/caddy/Caddyfile || printf '\nimport /etc/caddy/sites/*.caddy\n' >> /etc/caddy/Caddyfile
  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
  # Redémarrage (et non reload) pour que Caddy prenne son nouveau groupe.
  systemctl restart caddy
else
  etape "5/6 Nginx + HTTPS"
  remplacer "$DOSSIER/deploy/nginx-urbasign.conf" > /etc/nginx/sites-available/urbasign
  ln -sf /etc/nginx/sites-available/urbasign /etc/nginx/sites-enabled/urbasign
  rm -f /etc/nginx/sites-enabled/default
  nginx -t
  systemctl enable --now nginx
  systemctl reload nginx
  certbot --nginx -d "$DOMAINE" --non-interactive --agree-tos -m "$EMAIL" --redirect
fi

# -----------------------------------------------------------------------------
etape "6/6 Terminé"
cat <<EOF

API en ligne : https://$DOMAINE/api/signalements

Étapes restantes :
  - Créer l'administrateur :
      cd $DOSSIER && sudo -u $UTILISATEUR_DEPLOY php artisan app:create-admin
  - Ajouter la clé publique GitHub Actions dans :
      /home/$UTILISATEUR_DEPLOY/.ssh/authorized_keys
EOF
