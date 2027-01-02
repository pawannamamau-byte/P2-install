#!/usr/bin/env bash
# P2 server v8 - one-paste setup for Ubuntu 22.04 / 24.04 (Hostinger VPS). Safe to run again: it keeps your settings.
set -Eeuo pipefail
ROOT="${P2_ROOT:-}"; APP="$ROOT/opt/p2"; ETC="$ROOT/etc/p2"; ENVF="$ETC/p2.env"; BIN="$ROOT/usr/local/bin/p2"
INPUT="${P2_INPUT:-/dev/tty}"; SYS=1; [ "${P2_SKIP_SYSTEM:-0}" = 1 ] && SYS=0
EXPECT_SHA="16c275aaa47589080e83036001e48923ed970a0cb706aa6726daf662bcaa3483"
say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }
ok()   { printf '  \033[32mOK\033[0m  %s\n' "$*"; }
warn() { printf '  \033[33mNOTE\033[0m %s\n' "$*"; }
die()  { printf '\n\033[31mSTOPPED:\033[0m %s\n\n' "$*" >&2; exit 1; }
ask()  { local q="$1" d="${2:-}" a=""; if [ -n "$d" ]; then printf '  %s [%s]: ' "$q" "$d" >&2; else printf '  %s: ' "$q" >&2; fi; IFS= read -r a <&9 || a=""; a="${a%$'\r'}"; REPLY="${a:-$d}"; }
ask_secret() { printf '  %s (what you type is hidden): ' "$1" >&2; if [ -n "${P2_INPUT:-}" ]; then IFS= read -r REPLY <&9 || REPLY=""; else IFS= read -r -s REPLY <&9 || REPLY=""; fi; echo >&2; REPLY="${REPLY%$'\r'}"; }
trap 'die "Something went wrong at line $LINENO. Copy the last 15 lines on the screen and show them to Claude."' ERR

[ "$SYS" = 1 ] && [ "$(id -u)" != 0 ] && die "This must run as root. In the Hostinger browser terminal you are already root."
[ -r "$INPUT" ] || die "Cannot read your typing. Open the Hostinger browser terminal and run it again."
exec 9< "$INPUT"

say "1/7  Unpacking the program files"
mkdir -p "$APP"
PAY="${P2_PAYLOAD:-/root/p2.txz}"; PD="${P2_PARTS_DIR:-/root}"
if [ "$SYS" = 1 ] && ! command -v xz >/dev/null 2>&1; then apt-get update -y -qq && apt-get install -y -qq xz-utils >/dev/null; fi
if ls "$PD"/p2.part* >/dev/null 2>&1; then ls "$PD"/p2.part* | sort | xargs cat | base64 -d > "$PAY" 2>/dev/null || die "A program part is damaged. Paste the parts again, one by one, from part 1."; fi
[ -s "$PAY" ] || die "The program parts are missing. Paste part 1 to part 0 first, each one must say OK."
GOT="$(sha256sum "$PAY" | cut -d' ' -f1)"
[ "$GOT" = "$EXPECT_SHA" ] || die "The parts do not fit together (code $GOT). Paste all the parts again, from part 1, each one must say OK."
tar -xJf "$PAY" -C "$APP" --no-overwrite-dir; chmod 755 "$APP"
rm -f "$PD"/p2.part*
ok "program files are complete and checked ($(ls "$APP" | wc -l) items)"

if [ "$SYS" = 1 ]; then
  say "2/7  Installing the needed programs (about 2 minutes)"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y -qq
  apt-get install -y -qq curl ca-certificates gnupg openssl tar gzip debian-keyring debian-archive-keyring apt-transport-https >/dev/null
  NV="$(node -v 2>/dev/null | sed 's/^v//;s/\..*//' || true)"
  if [ -z "${NV:-}" ] || [ "${NV:-0}" -lt 18 ]; then
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash - >/dev/null 2>&1
    apt-get install -y -qq nodejs >/dev/null
  fi
  ok "Node $(node -v)"
  if ! command -v caddy >/dev/null 2>&1; then
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
    curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
    apt-get update -y -qq; apt-get install -y -qq caddy >/dev/null
  fi
  ok "Caddy (gives the server its https lock)"
  id p2 >/dev/null 2>&1 || useradd --system --home-dir /var/lib/p2 --shell /usr/sbin/nologin p2
  say "3/7  Installing the program parts"
  chown -R root:root "$APP"
else
  say "2/7  (test run: system programs skipped)"; say "3/7  Installing the program parts"
fi
if [ "${P2_SKIP_NPM:-0}" != 1 ]; then (cd "$APP" && npm install --omit=dev --no-audit --no-fund --loglevel=error >/dev/null); fi
ok "parts installed"

say "4/7  Your settings"
mkdir -p "$ETC"; chmod 700 "$ETC"
KEEP=n
if [ -f "$ENVF" ]; then ask "Settings from the last run were found. Keep them? (y/n)" "y"; [ "$REPLY" = "y" ] || [ "$REPLY" = "Y" ] && KEEP=y; fi
DOMAIN=""
if [ "$SYS" = 1 ]; then
  IP="$(curl -4 -fsS --max-time 8 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 8 https://ifconfig.me 2>/dev/null || true)"
  if [ -n "${P2_DOMAIN:-}" ]; then DOMAIN="$P2_DOMAIN"; else
    HN=""; [ -n "$IP" ] && HN="$(getent hosts "$IP" 2>/dev/null | awk '{print $2}' | head -1 || true)"
    case "$HN" in *.hstgr.cloud) DOMAIN="$HN" ;; esac
    [ -z "$DOMAIN" ] && { H2="$(hostname -f 2>/dev/null || true)"; case "$H2" in *.hstgr.cloud) DOMAIN="$H2" ;; esac; }
    if [ -n "$DOMAIN" ]; then FW="$(getent ahostsv4 "$DOMAIN" 2>/dev/null | awk '{print $1; exit}' || true)"; [ -n "$IP" ] && [ "$FW" != "$IP" ] && { warn "$DOMAIN does not point to this server yet, using a backup name"; DOMAIN=""; }; fi
    [ -z "$DOMAIN" ] && [ -n "$IP" ] && DOMAIN="${IP//./-}.sslip.io"
    [ -z "$DOMAIN" ] && die "Could not find the server's internet address. Check that the server is running in hPanel and try again."
    ask "Web address of the server (press Enter to accept)" "$DOMAIN"; DOMAIN="$REPLY"
  fi
else DOMAIN="${P2_DOMAIN:-test.example.com}"; fi
DOMAIN="${DOMAIN#https://}"; DOMAIN="${DOMAIN%%/*}"
ok "address: https://$DOMAIN"

setv() { local f="$ENVF" t; t="$(mktemp)"; grep -v "^$1=" "$f" > "$t" || true; printf '%s=%s\n' "$1" "$2" >> "$t"; install -m 600 "$t" "$f"; rm -f "$t"; }
if [ "$KEEP" = y ]; then
  setv PUBLIC_URL "https://$DOMAIN"; setv HOST 127.0.0.1; setv PORT 8080; setv TRUST_PROXY 1
  ok "kept your old settings (key, account, access keys)"
else
  echo
  echo "  Now three questions. Press Enter to accept the value in [brackets]."
  OK=0
  for try in 1 2 3; do
    ask_secret "Paste the SERVER KEY (64 letters/numbers). Never send it to anyone"
    SK="$(printf '%s' "$REPLY" | tr -d ' \t\r\n' | sed 's/^0x//I' | tr 'A-F' 'a-f')"
    if printf '%s' "$SK" | grep -Eq '^[0-9a-f]{64}$'; then
      KA="$(cd "$APP" && SKV="$SK" node -e "console.log(require('./lib').addrOf(process.env.SKV))" 2>/dev/null || true)"
      if [ -n "$KA" ]; then OK=1; break; fi
    fi
    warn "that is not a 64 letter/number key. Try again ($try of 3)."
  done
  [ "$OK" = 1 ] || die "No valid key. Run the file again when you have it."
  ok "this key belongs to address $KA   (check that it is the address you expect)"
  while :; do ask "Your own P2P.me account address" "0x7D5f8a6c1608B2AdCc71fe000c68Ce14788b3241"; ACC="$REPLY"; printf '%s' "$ACC" | grep -Eq '^0x[0-9a-fA-F]{40}$' && break; warn "an address is 0x and then 40 letters/numbers"; done
  ask "Your name (friends see it on their Server Link script)" "Pawan"; OWNER="$(printf '%s' "$REPLY" | tr -cd 'A-Za-z0-9 .-' | cut -c1-24)"; [ -n "$OWNER" ] || OWNER=Owner
  RELAY="b35d1f10f8694fafbeda91cb2a899d3af04dcff4e87117087de0cb3fdc86e861db62a073dae4cf0cd75e85dc73c5036a0208a516d4edf84df83a768770c2e2d2"
  VIEWK="$(openssl rand -hex 10)"; ADMK="$(openssl rand -hex 16)"
  umask 077; : > "$ENVF"; chmod 600 "$ENVF"
  { echo "PORT=8080"; echo "HOST=127.0.0.1"; echo "TRUST_PROXY=1"; echo "PUBLIC_URL=https://$DOMAIN"; echo "LIVE=0"; echo "ACCOUNT=$ACC"; echo "SK=$SK"; echo "RELAY=$RELAY"; echo "OWNER_NAME=$OWNER"; echo "VIEW_KEY=$VIEWK"; echo "ADMIN_KEY=$ADMK"; } >> "$ENVF"
  umask 022
  ok "settings saved in a private file (only the server can read it)"
fi
umask 022
getv() { grep -E "^$1=" "$ENVF" | head -1 | cut -d= -f2-; }

say "5/7  The helper command called p2"
mkdir -p "$(dirname "$BIN")"
cat > "$BIN" <<'HELPER'
#!/usr/bin/env bash
ENVF="${P2_ENV:-/etc/p2/p2.env}"
getv() { grep -E "^$1=" "$ENVF" | head -1 | cut -d= -f2-; }
setv() { local t; t="$(mktemp)"; grep -v "^$1=" "$ENVF" > "$t" || true; printf '%s=%s\n' "$1" "$2" >> "$t"; install -m 600 "$t" "$ENVF"; rm -f "$t"; }
PORT="$(getv PORT)"; PORT="${PORT:-8080}"; VIEW="$(getv VIEW_KEY)"; PUB="$(getv PUBLIC_URL)"
case "${1:-help}" in
  status)  systemctl --no-pager status p2 2>/dev/null | head -8; echo; curl -fsS "http://127.0.0.1:$PORT/report?k=$VIEW" | head -"${2:-45}" ;;
  report)  curl -fsS "http://127.0.0.1:$PORT/report?k=$VIEW" ;;
  logs)    journalctl -u p2 -n "${2:-80}" --no-pager ;;
  restart) systemctl restart p2 && echo "restarted" ;;
  links)   echo; echo "Live Server  : $PUB/live?k=$VIEW"; echo "Rival Watch  : $PUB/rivals?k=$VIEW"; echo "Admin key    : $(getv ADMIN_KEY)   (type it in Live Server > Settings)"; echo; echo "Save these in your phone's notes or a password manager. Do not post them anywhere."; echo ;;
  test)    setv LIVE 0; systemctl restart p2; echo "TEST mode: the server only watches and checks, it sends nothing." ;;
  live)
    echo "Only ONE server should accept. Right after this, set LIVE to 0 on Render (the old server)."
    printf 'Type yes to start accepting from this server: '; read -r a < "${P2_INPUT:-/dev/tty}"; [ "$a" = yes ] || { echo "not changed"; exit 0; }
    setv LIVE 1; systemctl restart p2; echo "This server is now ACCEPTING (LIVE)." ;;
  set-key)
    printf 'Paste the new SERVER KEY (hidden): '; read -r -s k < "${P2_INPUT:-/dev/tty}"; echo
    k="$(printf '%s' "$k" | tr -d ' \t\r\n' | sed 's/^0x//I' | tr 'A-F' 'a-f')"
    printf '%s' "$k" | grep -Eq '^[0-9a-f]{64}$' || { echo "not a 64 letter/number key. Nothing changed."; exit 1; }
    setv SK "$k"; systemctl restart p2; echo "new key saved, server restarted" ;;
  *) cat <<'H'
p2 status   how it is doing (first lines of the report)
p2 report   the whole text report
p2 links    the two page addresses and your admin key
p2 logs     the last 80 lines of what the program wrote (p2 logs 200 for more)
p2 test     watch and check only, send nothing
p2 live     start accepting (asks you to type yes)
p2 restart  restart the program
p2 set-key  change the server key (hidden typing)
H
  ;;
esac
HELPER
chmod 755 "$BIN"; ok "type  p2 help  any time"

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

if [ "$SYS" = 1 ]; then
  say "6/7  Starting the server and the https lock"
  if ss -ltn 2>/dev/null | grep -E ':(80|443) ' | grep -vq caddy && ! systemctl is-active --quiet caddy; then warn "something else already uses port 80 or 443 on this server. If the https check below fails, tell Claude."; fi
  cat > /etc/systemd/system/p2.service <<UNIT
[Unit]
Description=P2 accept server
After=network-online.target
Wants=network-online.target
[Service]
User=p2
WorkingDirectory=/opt/p2
EnvironmentFile=/etc/p2/p2.env
Environment=DATA_DIR=/var/lib/p2
StateDirectory=p2
StateDirectoryMode=0700
ExecStart=/usr/bin/env node server.js
Restart=always
RestartSec=2
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=full
LimitNOFILE=65535
[Install]
WantedBy=multi-user.target
UNIT
  [ -f /etc/caddy/Caddyfile ] && [ ! -f /etc/caddy/Caddyfile.p2bak ] && cp /etc/caddy/Caddyfile /etc/caddy/Caddyfile.p2bak
  cat > /etc/caddy/Caddyfile <<CADDY
$DOMAIN {
    encode gzip
    reverse_proxy 127.0.0.1:8080
    header -Server
}
CADDY
  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1 || die "The https setup file did not pass its check."
  install_update_helper
  systemctl daemon-reload; systemctl enable p2 >/dev/null 2>&1; systemctl restart p2
  systemctl enable caddy >/dev/null 2>&1; systemctl restart caddy
  ok "program started"
  say "7/7  Checking"
  for i in $(seq 1 25); do curl -fsS --max-time 3 "http://127.0.0.1:8080/health" >/dev/null 2>&1 && break; sleep 1; done
  curl -fsS --max-time 3 "http://127.0.0.1:8080/health" >/dev/null 2>&1 && ok "the program answers" || die "The program did not start. Type:  p2 logs  and show Claude the lines."
  sleep 6
  node -e '
    const http=require("http");http.get("http://127.0.0.1:8080/api/live?k="+process.argv[1],r=>{let b="";r.on("data",d=>b+=d);r.on("end",()=>{try{const j=JSON.parse(b);const a=j.accounts[0];
    console.log("  Mode        : "+(j.live?"LIVE (accepting)":"TEST (only checking)"));
    console.log("  Your account: "+(a?(a.ready?"READY":"NOT READY: "+a.why):"not set up: "+j.ownWhy));
    console.log("  Speed to Base: "+(j.seqMs==null?"still measuring (check again in a minute)":Math.round(j.seqMs)+" ms - "+j.verdict));}catch(e){console.log("  could not read the status yet")}})}).on("error",()=>console.log("  could not read the status yet"))' "$(getv VIEW_KEY)"
  sleep 2
  HTTPS=0; for i in $(seq 1 20); do curl -fsS --max-time 5 "https://$DOMAIN/health" >/dev/null 2>&1 && { HTTPS=1; break; }; sleep 4; done
  [ "$HTTPS" = 1 ] && ok "https lock works: https://$DOMAIN" || warn "The https lock is not ready yet. It can take a minute. Open https://$DOMAIN/health in your phone browser; if it says ok, all is fine. If not, tell Claude."
else
  say "6/7  (test run: system start skipped)"; say "7/7  (test run)"
fi
echo
echo "================  DONE  ================"
echo "Two pages for your phone (save them):"
echo "  Live Server : https://$DOMAIN/live?k=$(getv VIEW_KEY)"
echo "  Rival Watch : https://$DOMAIN/rivals?k=$(getv VIEW_KEY)"
echo "  Admin key   : $(getv ADMIN_KEY)"
echo "Type  p2 links  to see these again. The server starts in TEST mode: it accepts nothing yet."
echo "========================================"
exit 0
