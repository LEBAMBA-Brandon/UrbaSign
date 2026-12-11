#!/usr/bin/env bash
# =============================================================================
# Mise à jour de l'API UrbaSign sur le VPS (lancé par GitHub Actions,
# ou à la main par l'utilisateur "deploy") :
#
#   bash /var/www/urbasign/deploy/deploy.sh
#
# Les photos (storage/app/public) et le .env ne sont pas suivis par git :
# ils restent intacts d'un déploiement à l'autre, contrairement à Railway.
# =============================================================================
set -euo pipefail

DOSSIER="/var/www/urbasign"
BRANCHE="${BRANCHE:-api-laravel}"

cd "$DOSSIER"

# Mode maintenance pendant la mise à jour (les requêtes reçoivent un 503 court).
php artisan down --retry=15 || true
# Quoi qu'il arrive (succès ou erreur), l'API est remise en ligne.
trap 'php artisan up' EXIT

git fetch --prune origin "$BRANCHE"
git reset --hard "origin/$BRANCHE"

composer install --no-dev --optimize-autoloader --no-interaction --no-progress
php artisan migrate --force
php artisan storage:link --force
php artisan optimize:clear
php artisan optimize

# Recharge PHP-FPM pour vider l'OPcache (seule commande sudo autorisée).
# Version détectée depuis le PHP installé (ex : 8.4 ou 8.5).
PHP_VERSION="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')"
sudo /usr/bin/systemctl reload "php$PHP_VERSION-fpm"

echo "Déploiement terminé : $(git rev-parse --short HEAD)"
