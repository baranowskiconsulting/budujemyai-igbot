#!/usr/bin/env bash
# Tokeny Meta -> poświadczenia n8n (zaszyfrowane), żeby workflowy nie czytały tokenów z bazy (nie trafiają do danych wykonań).
#   igMetaToken00001 = token użytkownika systemowego (z ustawienia.access_token, bez terminu)
#   igMetaStrona0001 = token strony FB (pobierany z Meta tym tokenem; potrzebny do sprawdzania obserwowania)
# Wołany przez instagram-setup.sh i przez narzedzia\instagram-sekrety.ps1 (opcja 2) po zapisaniu nowego tokenu. Bez restartu n8n.
# Próba lokalna: IG_PAGE_TOKEN podaje token strony bez pytania Meta.
set -euo pipefail
umask 077
N8N_C="${N8N_C:-n8n}"
PG_C="${PG_C:-n8n-postgres}"
KATALOG="${KATALOG:-$HOME/apps/n8n}"
cd "$KATALOG"

# Separator „|”: przy spacji pusta kolumna znikałaby, a kolejne wartości przesuwały się.
wiersz="$(docker exec "$PG_C" psql -U instagram -d instagram -tA -F '|' -c \
  "select coalesce(access_token, ''), coalesce(page_id, ''), api_url from ustawienia where id = 1")"
IFS='|' read -r t pid api <<< "$wiersz" || true
if [ -z "${t:-}" ] || [ -z "${pid:-}" ]; then echo "tokeny: brak tokenu albo strony w bazie, pomijam"; exit 0; fi

if [ -n "${IG_PAGE_TOKEN:-}" ]; then
  pt="$IG_PAGE_TOKEN"
else
  odp="$(printf 'header = "Authorization: Bearer %s"\n' "$t" | curl -s --max-time 20 -K - "$api/$pid?fields=access_token" || true)"
  pt="$(printf '%s' "$odp" | jq -r '.access_token // empty' 2>/dev/null || true)"
  if [ -z "$pt" ]; then
    echo "BLAD: Meta nie dala tokenu strony: $(printf '%s' "$odp" | jq -c '.error | {message, code}' 2>/dev/null || echo "$odp" | head -c 200)"
    exit 1
  fi
fi
# Tokeny przez zmienne środowiska (nie w argumentach jq widocznych na liście procesów).
IG_T="$t" IG_P="$pt" jq -n '[
  {id: "igMetaToken00001", name: "Instagram — token Meta (użytkownik systemowy)", type: "httpHeaderAuth",
   data: {name: "Authorization", value: ("Bearer " + env.IG_T)}},
  {id: "igMetaStrona0001", name: "Instagram — token strony FB", type: "httpHeaderAuth",
   data: {name: "Authorization", value: ("Bearer " + env.IG_P)}}
]' > cred-ig-t.json
docker cp cred-ig-t.json "$N8N_C":/tmp/cred-ig-t.json
rm -f cred-ig-t.json
docker exec "$N8N_C" sh -c 'n8n import:credentials --input=/tmp/cred-ig-t.json >/dev/null 2>&1; rc=$?; rm -f /tmp/cred-ig-t.json; exit $rc'
echo "tokeny OK (token ${#t} znakow, token strony ${#pt} znakow)"
