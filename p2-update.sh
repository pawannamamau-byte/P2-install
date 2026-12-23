#!/usr/bin/env bash
# P2 server update: replaces the program files only. Your keys, friends, settings and history are not touched.
set -Eeuo pipefail
B="${P2_BASE:-https://raw.githubusercontent.com/pawannamamau-byte/p2-install/main}"
APP="${P2_APP:-/opt/p2}"; EXPECT_SHA="247081bd3c0f46204661d06c68d45eb77d73760ecde9dc713aa375be6db385c6"
say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
ok()  { printf '  \033[32mOK\033[0m  %s\n' "$*"; }
die() { printf '\n\033[31mSTOPPED:\033[0m %s\n\n' "$*" >&2; exit 1; }
trap 'die "Something went wrong at line $LINENO. Nothing was changed if this came before step 3. Show the last 15 lines to Claude."' ERR
[ "$(id -u)" = 0 ] || [ -n "${P2_APP:-}" ] || die "This must run as root (the Hostinger browser terminal already is)."
[ -d "$APP" ] || die "The server program was not found in $APP. Is this the right server?"
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT

say "1/3  Downloading the new program files"
curl -fsSL --max-time 60 "$B/p2.txz" -o "$D/p2.txz" || die "Could not download p2.txz from GitHub. Check that the file is uploaded in your p2-install repository."
GOT="$(sha256sum "$D/p2.txz" | cut -d' ' -f1)"
[ "$GOT" = "$EXPECT_SHA" ] || die "GitHub still shows the OLD p2.txz (or the wrong one). GitHub can take up to 5 minutes to show a new file. Wait 5 minutes and run this again. Nothing was changed."
ok "downloaded and checked"

say "2/3  Keeping a copy of the old program, then replacing it"
OLD="$(dirname "$APP")/p2.previous"; rm -rf "$OLD"; mkdir -p "$OLD"
(cd "$APP" && tar --exclude=./node_modules -cf - .) | tar -xf - -C "$OLD"
tar -xJf "$D/p2.txz" -C "$APP"
[ -d "$APP/node_modules" ] || (cd "$APP" && npm install --omit=dev --no-audit --no-fund --loglevel=error >/dev/null)
VER="$(cd "$APP" && node -e "console.log(require('./package.json').version)")"
ok "program files replaced (version $VER). The old files are kept in $OLD"

HELP="${P2_BIN:-/usr/local/bin/p2}"
if [ -f "$HELP" ] && ! grep -q '^  update)' "$HELP"; then
  sed -i "/^  restart) /i\\  update)  curl -fsSL $B/p2-update.sh | bash ;;" "$HELP" || true
  sed -i "/^p2 restart /a p2 update   get the newest program from GitHub (keeps all settings)" "$HELP" || true
fi

say "3/3  Restarting"
if [ -z "${P2_APP:-}" ]; then
  systemctl restart p2; sleep 4
  systemctl is-active --quiet p2 || die "The server did not start. Type:  p2 logs  and show the last lines to Claude. To go back: cp -a $OLD/. $APP/ && systemctl restart p2"
  ok "the server is running again"
  p2 status 12 2>/dev/null || true
fi
echo; echo "Updated to version $VER. NEW: Base live now shows the winner's tip for EVERY order (read with free Base addresses only). Tap any order there to tip more than that winner: pick the size range and your tip, Save. If he still beats you, the rule stops and a flag shows in the Flags tab. Rival Tip Rules from Why lost, Rival Forecast, Auto for friends are included. Manual works exactly as in 8.14.0."
