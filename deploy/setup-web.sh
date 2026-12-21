#!/usr/bin/env bash
# =============================================================================
# Héberge les sites web Flutter de Tala et Mono sur le VPS, à côté de l'API.
# Pourquoi : certains fournisseurs internet au Gabon n'arrivent pas à joindre
# Vercel ; le VPS, lui, est joignable. Vercel reste en place pour le reste du monde.
#
# À lancer en root depuis le VPS, APRÈS setup-vps.sh (Caddy doit tourner) :
#
#   curl -fsSLO https://raw.githubusercontent.com/LEBAMBA-Brandon/UrbaSign/api-laravel/deploy/setup-web.sh
#   sudo bash setup-web.sh
#
# Ce que fait le script :
#   1. crée l'utilisateur "webci" et les dossiers /var/www/urbasign-web/{tala,mono} ;
#   2. installe la commande de réception des sites (seule commande permise à GitHub) ;
#   3. crée la clé SSH de GitHub Actions, limitée à cette commande ;
#   4. ajoute les deux sites à Caddy (HTTPS automatique) ;
#   5. affiche les deux valeurs à copier dans les secrets GitHub.
#
# Le script peut être relancé : il ne recrée pas la clé si elle existe déjà.
# =============================================================================
set -euo pipefail

DOMAINE_TALA="${DOMAINE_TALA:-tala.77-216-241-18.sslip.io}"
DOMAINE_MONO="${DOMAINE_MONO:-mono.77-216-241-18.sslip.io}"
HOTE_SSH="${HOTE_SSH:-77.216.241.18}"
BRANCHE="${BRANCHE:-api-laravel}"
SOURCE="https://raw.githubusercontent.com/LEBAMBA-Brandon/UrbaSign/$BRANCHE/deploy"
UTILISATEUR=webci
BASE=/var/www/urbasign-web
CLE=/root/.urbasign-web-ci

etape() { printf '\n\033[1;34m==> %s\033[0m\n' "$1"; }

[[ $EUID -eq 0 ]] || { echo "Lancer ce script en root : sudo bash setup-web.sh"; exit 1; }
systemctl is-active --quiet caddy || { echo "Caddy ne tourne pas : lancer d'abord setup-vps.sh."; exit 1; }

# Fichiers compagnons : pris à côté du script s'ils y sont, sinon téléchargés.
ICI="$(cd "$(dirname "$0")" && pwd)"
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT
for f in recevoir-web.sh caddy-urbasign-web.caddy; do
  if [[ -f "$ICI/$f" ]]; then cp "$ICI/$f" "$TEMP/$f"; else curl -fsSL "$SOURCE/$f" -o "$TEMP/$f"; fi
done

# -----------------------------------------------------------------------------
etape "1/5 Utilisateur $UTILISATEUR et dossiers des sites"
id "$UTILISATEUR" >/dev/null 2>&1 || adduser --disabled-password --gecos "" "$UTILISATEUR"
install -d -m 755 -o "$UTILISATEUR" -g "$UTILISATEUR" "$BASE"
for app in tala mono; do
  if [[ ! -f "$BASE/$app/index.html" ]]; then
    # Page d'attente, remplacée au premier envoi depuis GitHub Actions.
    install -d -m 755 -o "$UTILISATEUR" -g "$UTILISATEUR" "$BASE/$app"
    printf '<!DOCTYPE html><meta charset="utf-8"><title>%s</title><p>Mise en ligne en cours…</p>\n' "$app" \
      > "$BASE/$app/index.html"
    chown "$UTILISATEUR:$UTILISATEUR" "$BASE/$app/index.html"
  fi
done

# -----------------------------------------------------------------------------
etape "2/5 Commande de réception des sites"
install -m 755 -o root -g root "$TEMP/recevoir-web.sh" /usr/local/bin/urbasign-recevoir-web

# -----------------------------------------------------------------------------
etape "3/5 Clé SSH de GitHub Actions (limitée à la réception des sites)"
if [[ ! -f $CLE ]]; then
  ssh-keygen -q -t ed25519 -N "" -C "github-actions-web-urbasign" -f "$CLE"
fi
chmod 600 "$CLE"
install -d -m 700 -o "$UTILISATEUR" -g "$UTILISATEUR" "/home/$UTILISATEUR/.ssh"
# restrict : ni shell, ni redirection de ports, ni terminal ; seulement la commande imposée.
printf 'restrict,command="/usr/local/bin/urbasign-recevoir-web" %s\n' "$(cat "$CLE.pub")" \
  > "/home/$UTILISATEUR/.ssh/authorized_keys"
chown "$UTILISATEUR:$UTILISATEUR" "/home/$UTILISATEUR/.ssh/authorized_keys"
chmod 600 "/home/$UTILISATEUR/.ssh/authorized_keys"

# Lecture de la config SSH. « sshd -T » peut échouer (ex : Ubuntu récent, où le
# dossier /run/sshd n'existe que pendant une connexion) : on ne bloque pas le script.
install -d -m 755 /run/sshd 2>/dev/null || true
CONFIG_SSH=$(sshd -T 2>/dev/null || true)
# Here-strings (<<<) plutôt que des pipes : avec pipefail, un « grep -q » qui
# s'arrête tôt peut faire échouer la commande précédente (SIGPIPE).
PORT_SSH=$(awk '/^port / && !vu {print $2; vu=1}' <<<"$CONFIG_SSH")
PORT_SSH="${PORT_SSH:-22}"
if [[ -z $CONFIG_SSH ]]; then
  echo "Config SSH illisible : port 22 supposé."
elif grep -qi '^allowusers' <<<"$CONFIG_SSH" \
  && ! grep -i '^allowusers' <<<"$CONFIG_SSH" | grep -qw "$UTILISATEUR"; then
  echo "ATTENTION : AllowUsers est réglé dans la config SSH et n'inclut pas $UTILISATEUR."
  echo "            Ajoutez-le, sinon GitHub Actions ne pourra pas se connecter."
fi

# -----------------------------------------------------------------------------
etape "4/5 Sites Caddy (HTTPS automatique)"
install -d /etc/caddy/sites
sed -e "s|__DOMAINE_TALA__|$DOMAINE_TALA|g" -e "s|__DOMAINE_MONO__|$DOMAINE_MONO|g" \
  "$TEMP/caddy-urbasign-web.caddy" > /etc/caddy/sites/urbasign-web.caddy
grep -qF 'import /etc/caddy/sites/*.caddy' /etc/caddy/Caddyfile || printf '\nimport /etc/caddy/sites/*.caddy\n' >> /etc/caddy/Caddyfile
# Validation avant rechargement : une erreur arrête le script sans toucher aux sites en ligne.
caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
systemctl reload caddy

# -----------------------------------------------------------------------------
etape "5/5 Terminé"
if [[ $PORT_SSH == 22 ]]; then HOTE_CONNU="$HOTE_SSH"; else HOTE_CONNU="[$HOTE_SSH]:$PORT_SSH"; fi
cat <<EOF

Sites (page d'attente jusqu'au premier envoi depuis GitHub) :
  https://$DOMAINE_TALA
  https://$DOMAINE_MONO

Copiez ces deux valeurs dans GitHub → Settings → Secrets and variables → Actions,
onglet « Secrets », bouton « New repository secret ».

---- Secret VPS_WEB_SSH_KEY (de -----BEGIN à -----END inclus) ----
$(cat "$CLE")
---- Fin de VPS_WEB_SSH_KEY ----

---- Secret VPS_WEB_KNOWN_HOSTS (une seule ligne) ----
$HOTE_CONNU $(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)
---- Fin de VPS_WEB_KNOWN_HOSTS ----

Port SSH détecté : $PORT_SSH
EOF
