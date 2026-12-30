#!/usr/bin/env bash
# P2_VERSION=8.28.0
# P2 server update: replaces the program files only. Your keys, friends, settings and history are not touched.
set -Eeuo pipefail
B="${P2_BASE:-https://raw.githubusercontent.com/pawannamamau-byte/p2-install/main}"
APP="${P2_APP:-/opt/p2}"; EXPECT_SHA="2035c9a753fc11bfb76b44e57967beddd5b12b71f117e7a0fa2a2648c1b99259"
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
tar -xJf "$D/p2.txz" -C "$APP" --no-overwrite-dir; chmod 755 "$APP"; chmod -R go+rX "$APP"
[ -d "$APP/node_modules" ] || (cd "$APP" && npm install --omit=dev --no-audit --no-fund --loglevel=error >/dev/null)
VER="$(cd "$APP" && node -e "console.log(require('./package.json').version)")"
ok "program files replaced (version $VER). The old files are kept in $OLD"

HELP="${P2_BIN:-/usr/local/bin/p2}"
if [ -f "$HELP" ] && ! grep -q '^  update)' "$HELP"; then
  sed -i "/^  restart) /i\\  update)  curl -fsSL $B/p2-update.sh | bash ;;" "$HELP" || true
  sed -i "/^p2 restart /a p2 update   get the newest program from GitHub (keeps all settings)" "$HELP" || true
fi

# ---- update helper: lets the "Update" tab of the Live page start the normal update. Installed by every update and by the first setup. ----
install_update_helper() {
  local R=/usr/local/bin/p2-upd-run T; mkdir -p /usr/local/bin; T="$(mktemp /usr/local/bin/.p2-upd-run.XXXXXX)"
  cat > "$T" <<'RUNNER'
#!/usr/bin/env bash
# P2 update helper. Runs as root. systemd starts it ONLY when the Live page "Update" tab leaves a request file.
# It does what the  p2 update  command does: downloads the update file from your GitHub and runs it (or goes back to the saved previous program). Nothing else.
D="${P2_STATE:-/var/lib/p2}"; REQ="$D/update.request"; ST="$D/update.status"; LOG="$D/update.log"; APP="${P2_APPDIR:-/opt/p2}"; PREV="${P2_PREVDIR:-/opt/p2.previous}"
export P2_BASE="${P2_BASE:-https://raw.githubusercontent.com/pawannamamau-byte/p2-install/main}"
MODE="$(head -c 16 "$REQ" 2>/dev/null | tr -d '\r\n ' || true)"; rm -f "$REQ"
case "$MODE" in update|rollback) ;; *) exit 0 ;; esac
if [ -f "$ST" ] && grep -q '"state":"running"' "$ST" && [ $(( $(date +%s) - $(stat -c %Y "$ST") )) -lt 600 ]; then exit 0; fi
start=$(date +%s)
wst() { printf '{"state":"%s","mode":"%s","start":%s,"end":%s,"version":"%s"}\n' "$1" "$MODE" "$start" "$2" "$3" > "$ST.tmp"; chmod 644 "$ST.tmp"; mv -f "$ST.tmp" "$ST"; }
ver() { (cd "$APP" && node -e "console.log(require('./package.json').version)" 2>/dev/null) || echo '?'; }
wst running 0 "$(ver)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
s=failed
if [ "$MODE" = rollback ]; then
  if [ -f "$PREV/package.json" ] && cp -a "$PREV/." "$APP/" && systemctl restart p2; then s=done; echo "went back to the previous program" > "$LOG"; else echo "could not go back (is a previous program saved?)" > "$LOG"; fi
else
  if curl -fsSL --max-time 60 "$P2_BASE/p2-update.sh" -o "$T/u.sh" > "$LOG" 2>&1 && bash "$T/u.sh" >> "$LOG" 2>&1; then s=done; fi
fi
sed -i 's/\x1b\[[0-9;]*m//g' "$LOG" 2>/dev/null || true
chmod 644 "$LOG" 2>/dev/null || true
wst "$s" "$(date +%s)" "$(ver)"
RUNNER
  chmod 755 "$T"; mv -f "$T" "$R"
  cat > /etc/systemd/system/p2-upd.service <<'UNIT'
[Unit]
Description=P2 update helper (runs the normal update when the Live page asks)
[Service]
Type=oneshot
TimeoutStartSec=900
ExecStart=/usr/local/bin/p2-upd-run
UNIT
  cat > /etc/systemd/system/p2-upd.path <<'UNIT'
[Unit]
Description=Waits for an update request from the P2 Live page
[Path]
PathExists=/var/lib/p2/update.request
[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload; systemctl enable --now p2-upd.path >/dev/null 2>&1 || true
}

if [ -z "${P2_APP:-}" ]; then install_update_helper; ok "update helper installed (the Update tab of the Live page can now update this server)"; fi

say "3/3  Restarting"
if [ -z "${P2_APP:-}" ]; then
  systemctl restart p2; sleep 4
  systemctl is-active --quiet p2 || die "The server did not start. Type:  p2 logs  and show the last lines to Claude. To go back: cp -a $OLD/. $APP/ && systemctl restart p2"
  ok "the server is running again"
  p2 status 12 2>/dev/null || true
fi
echo; echo "Updated to version $VER. NEW: Auto now keeps a table of every rival and every size range. A rival who is WITH the account in a range is always followed (his newest tip + 10 %), even if his announcement for the order comes late. Open the Auto window to see it. The strongest rival you can afford is followed; a manual rule never pays less than Auto. (You can also update from the Update tab of the Live page: no console needed.)"
