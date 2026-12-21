#!/usr/bin/env bash
# Reçoit un site web Flutter envoyé par GitHub Actions et le met en ligne.
#
# Installé dans /usr/local/bin/urbasign-recevoir-web par setup-web.sh.
# C'est la SEULE commande que la clé SSH de GitHub Actions peut lancer
# (option command= dans ~webci/.ssh/authorized_keys) : même si la clé fuitait,
# elle ne permettrait que de remplacer les fichiers des deux sites.
#
# Utilisation côté GitHub : tar -C build/web -czf - . | ssh webci@VPS tala
set -euo pipefail

BASE=/var/www/urbasign-web
APP="${SSH_ORIGINAL_COMMAND:-${1:-}}"

case "$APP" in
  tala|mono) ;;
  *) echo "Application inconnue : « $APP ». Attendu : tala ou mono." >&2; exit 1 ;;
esac

# Extraction dans un dossier temporaire : le site en ligne n'est jamais à moitié copié.
TEMP=$(mktemp -d "$BASE/.$APP.XXXXXX")
trap 'rm -rf "$TEMP"' EXIT

# GNU tar refuse les chemins absolus et les « .. » : rien ne sort du dossier temporaire.
tar -xzf - -C "$TEMP" --no-same-owner --no-same-permissions

# Un lien symbolique pourrait faire servir un fichier du système par Caddy : on les retire.
find "$TEMP" -type l -delete

if [ ! -f "$TEMP/index.html" ]; then
  echo "Envoi refusé : index.html absent (build Flutter incomplet ?)." >&2
  exit 1
fi

# Lisible par Caddy, modifiable seulement par webci.
chmod -R u=rwX,go=rX "$TEMP"

# Bascule : l'ancien site est remplacé en deux renommages, presque instantanés.
ANCIEN="$BASE/.$APP.ancien"
rm -rf "$ANCIEN"
if [ -d "$BASE/$APP" ]; then mv "$BASE/$APP" "$ANCIEN"; fi
mv "$TEMP" "$BASE/$APP"
trap - EXIT
rm -rf "$ANCIEN"

echo "Site $APP mis à jour ($(find "$BASE/$APP" -type f | wc -l) fichiers)."
