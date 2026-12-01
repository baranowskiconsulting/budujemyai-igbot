#!/usr/bin/env bash
# Instagram (komentarz -> wiadomość) w n8n: baza "instagram", poświadczenia (raz), budowa i import workflowów, publikacja.
# Uruchamiać na serwerze z n8n (pliki z folderu n8n/ tego repozytorium leżą w $KATALOG/zrodla):
#   bash ~/apps/n8n/zrodla/instagram-setup.sh            (bez restartu n8n)
#   bash ~/apps/n8n/zrodla/instagram-setup.sh --restart  (restart n8n — tylko po zgodzie właściciela, ok. 1 min przerwy)
# Ustawienia przez zmienne środowiska (domyślne wartości pasują do docs/infrastruktura.md):
#   N8N_C, PG_C        nazwy kontenerów n8n i Postgresa
#   PG_HOST            nazwa hosta Postgresa widziana z kontenera n8n
#   PG_SUPER, N8N_DB   superużytkownik Postgresa i baza samego n8n (z POSTGRES_USER / POSTGRES_DB)
#   KATALOG, ZRODLA    folder stosu n8n i folder z tymi plikami
#   N8N_PUBLIC_URL     publiczny adres n8n (tylko do wypisania adresu dla Meta)
#   NTFY_TOPIC_FILE    plik z tematem ntfy (opcjonalnie; zapisywany w ustawieniach do własnego użytku)
#   IG_POWIADOM_ID     id workflowu błędów n8n (opcjonalnie; puste = bez powiadomień o błędach)
#   HEALTH_URL         adres /healthz n8n widziany z hosta
# Próba lokalna (proba-lokalna.sh) ustawia te zmienne na kontenery i katalog próbne.
# Idempotentny: ponowne uruchomienie nie nadpisuje sekretów, tokenu weryfikacyjnego ani haseł.
# Każdy krok kończy linia „krok N OK”; brak linii = krok do sprawdzenia.
set -euo pipefail
umask 077
N8N_C="${N8N_C:-n8n}"
PG_C="${PG_C:-n8n-postgres}"
PG_HOST="${PG_HOST:-postgres}"
PG_SUPER="${PG_SUPER:-n8n}"
N8N_DB="${N8N_DB:-n8n}"
KATALOG="${KATALOG:-$HOME/apps/n8n}"
ZRODLA="${ZRODLA:-$KATALOG/zrodla}"
N8N_PUBLIC_URL="${N8N_PUBLIC_URL:-https://n8n.example.com}"
NTFY_TOPIC_FILE="${NTFY_TOPIC_FILE:-$HOME/.config/igbot/ntfy-topic}"
export IG_POWIADOM_ID="${IG_POWIADOM_ID:-}"
cd "$KATALOG"

# --- 1. Rola i baza ---
# Uwaga: pliki .instagram-db-password i .credentials-instagram-imported decydują o tym, że sekrety nie są
# nadpisywane przy kolejnym uruchomieniu. Nie kasuj ich.
[ -f .instagram-db-password ] || openssl rand -hex 24 > .instagram-db-password
PW=$(cat .instagram-db-password)
# Hasło idzie potokiem (nie w argumentach polecenia, widocznych na liście procesów); to sam hex, bez cudzysłowów.
{ echo "SELECT 'CREATE ROLE instagram LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'instagram') \gexec"
  echo "ALTER ROLE instagram PASSWORD '$PW';"; } | docker exec -i "$PG_C" psql -q -v ON_ERROR_STOP=1 -U "$PG_SUPER" -d postgres
docker exec "$PG_C" psql -U "$PG_SUPER" -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = 'instagram'" | grep -q 1 \
  || docker exec "$PG_C" createdb -U "$PG_SUPER" -O instagram instagram
echo "krok 1 OK (rola i baza instagram)"

# --- 2. Schemat, wiersz ustawień, przykładowe hasła ---
docker exec -i "$PG_C" psql -q -v ON_ERROR_STOP=1 -U instagram -d instagram < "$ZRODLA/instagram-schema.sql"
VT=$(openssl rand -hex 20)
docker exec -i "$PG_C" psql -q -v ON_ERROR_STOP=1 -U instagram -d instagram -v vt="$VT" <<'SQL'
INSERT INTO ustawienia (id, verify_token) VALUES (1, :'vt') ON CONFLICT (id) DO NOTHING;
SQL
# Temat ntfy tylko, gdy plik jest (brak pliku nie kasuje zapisanego tematu).
if [ -f "$NTFY_TOPIC_FILE" ]; then
  docker exec -i "$PG_C" psql -q -v ON_ERROR_STOP=1 -U instagram -d instagram -v t="$(cat "$NTFY_TOPIC_FILE")" \
    <<< "UPDATE ustawienia SET ntfy_topic = :'t' WHERE id = 1;"
fi
docker exec -i "$PG_C" psql -q -v ON_ERROR_STOP=1 -U instagram -d instagram < "$ZRODLA/instagram-hasla.sql"
echo "krok 2 OK (tabele: $(docker exec "$PG_C" psql -U instagram -d instagram -tAc "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'"), aktywne hasła: $(docker exec "$PG_C" psql -U instagram -d instagram -tAc "SELECT count(*) FROM hasla WHERE aktywne"))"

# --- 3. Poświadczenia n8n: tylko raz (ponowny import nadpisałby sekrety wpisane przez właściciela) ---
if [ ! -f .credentials-instagram-imported ]; then
  # Do czasu wpisania prawdziwych sekretów: losowe, nikomu nieznane (każdy podpis zostanie odrzucony).
  IG_PW="$PW" IG_HOST="$PG_HOST" IG_A="$(openssl rand -hex 32)" IG_B="$(openssl rand -hex 32)" jq -n '[
    {id: "igPostgresBaza01", name: "Instagram — baza (Postgres)", type: "postgres",
     data: {host: env.IG_HOST, port: 5432, database: "instagram", user: "instagram", password: env.IG_PW, ssl: "disable"}},
    {id: "igSekretAplikA01", name: "Instagram — sekret A (nieużywany)", type: "crypto", data: {hmacSecret: env.IG_A}},
    {id: "igSekretAplikB01", name: "Instagram — sekret B (aplikacja Meta)", type: "crypto", data: {hmacSecret: env.IG_B}}
  ]' > cred-ig.json
  docker cp cred-ig.json "$N8N_C":/tmp/cred-ig.json
  rm -f cred-ig.json
  docker exec "$N8N_C" sh -c 'n8n import:credentials --input=/tmp/cred-ig.json; rc=$?; rm -f /tmp/cred-ig.json; exit $rc'
  touch .credentials-instagram-imported
fi
N8N_C="$N8N_C" PG_C="$PG_C" KATALOG="$KATALOG" bash "$ZRODLA/instagram-tokeny.sh"
echo "krok 3 OK (poświadczenia)"

# --- 4. Workflowy: budowa, import, publikacja ---
python3 -I "$ZRODLA/build_instagram.py" "$ZRODLA"
PLIKI="ig2-rozmowa ig1-odbior ig3-porzadki"
IDS="instagram2rozmow instagram1odbior instagram3porzad"
for f in $PLIKI; do
  docker cp "$ZRODLA/$f.json" "$N8N_C:/tmp/$f.json"
  docker exec "$N8N_C" sh -c "n8n import:workflow --input=/tmp/$f.json; rc=\$?; rm -f /tmp/$f.json; exit \$rc"
done
# Osobny port brokera: domyślny (5679) zajmuje działająca instancja n8n.
for id in $IDS; do
  docker exec -e N8N_RUNNERS_BROKER_PORT=5699 "$N8N_C" n8n publish:workflow --id="$id"
done
echo "krok 4 OK (workflowy zaimportowane i opublikowane; aktywne po restarcie n8n)"

# --- 5. Restart (tylko na wyraźne polecenie) ---
if [ "${1:-}" = "--restart" ]; then
  docker restart "$N8N_C" >/dev/null
  c=000
  for i in $(seq 1 40); do
    c=$(curl -s -o /dev/null -w '%{http_code}' "${HEALTH_URL:-http://127.0.0.1:5678/healthz}" || true)
    [ "$c" = 200 ] && break
    sleep 3
  done
  sleep 15   # healthz=200 przychodzi przed rejestracją webhooków: bez tej pauzy pierwsze wywołania dostają 404/502
  echo "krok 5 OK (restart, healthz: $c)"
else
  echo "krok 5 pominięty (bez --restart)"
fi
docker exec "$PG_C" psql -U "$PG_SUPER" -d "$N8N_DB" -tAc "select id, name, active from workflow_entity where id like 'instagram%' order by id" 2>/dev/null || true
echo "Adres dla Meta (Callback URL): $N8N_PUBLIC_URL/webhook/$(cat "$ZRODLA/ig-odbior-path.txt")"
