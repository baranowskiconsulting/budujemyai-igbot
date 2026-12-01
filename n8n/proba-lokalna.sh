#!/usr/bin/env bash
# Próba całego automatu na TYMCZASOWEJ kopii n8n i Postgresa na serwerze — bez dotykania produkcji i bez prawdziwego Meta.
# Wymaga: Docker, jq, openssl, curl, obraz n8nio/n8n:2.45.7 i postgres:17.11-alpine (pobierze je docker run).
# Uruchomienie na serwerze:  bash proba-lokalna.sh <katalog ze źródłami> > /tmp/igproba.log 2>&1; cat /tmp/igproba.log
# Udawane API Meta (mock_meta.py na hoście, na bramie sieci próbnej) zapisuje każde wywołanie do mock_log.
# Każde sprawdzenie kończy się linią OK albo BLAD; na końcu „PROBA OK” albo „PROBA NIEUDANA”. Kontenery sprzątane zawsze.
set -uo pipefail
SRC="$(cd "${1:?podaj katalog ze źródłami}" && pwd)"
T=igproba
DIR="$HOME/apps/n8n-igproba"
PORT=15678
IG=17841400000000000
BLEDY=0
sprawdz() { # opis, oczekiwane, otrzymane
  if [ "$2" = "$3" ]; then echo "  OK   $1"; else echo "  BLAD $1 (oczekiwane: $2, jest: $3)"; BLEDY=$((BLEDY+1)); fi
}
sprzataj() {
  docker rm -f $T-n8n $T-pg $T-mock >/dev/null 2>&1 || true
  docker network rm $T >/dev/null 2>&1 || true
  rm -rf "$DIR"
}
sprzataj
trap sprzataj EXIT
mkdir -p "$DIR/zrodla"
cp "$SRC"/instagram-schema.sql "$SRC"/instagram-hasla.sql "$SRC"/build_instagram.py "$SRC"/instagram-setup.sh \
   "$SRC"/instagram-tokeny.sh "$DIR/zrodla/"

echo "== kontenery próbne"
docker network create $T >/dev/null
docker run -d --name $T-pg --network $T -e POSTGRES_USER=n8n -e POSTGRES_PASSWORD=proba -e POSTGRES_DB=n8n \
  postgres:17.11-alpine >/dev/null
docker run -d --name $T-n8n --network $T -p 127.0.0.1:$PORT:5678 \
  -e N8N_ENCRYPTION_KEY="$(openssl rand -hex 24)" -e N8N_DIAGNOSTICS_ENABLED=false -e N8N_RUNNERS_ENABLED=true \
  -e N8N_BLOCK_ENV_ACCESS_IN_NODE=true -e GENERIC_TIMEZONE=Europe/Warsaw -e N8N_SECURE_COOKIE=false \
  n8nio/n8n:2.45.7 >/dev/null
for i in $(seq 1 60); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$PORT/healthz)" = 200 ] && \
  docker exec $T-pg pg_isready -U n8n >/dev/null 2>&1 && break
  sleep 2
done
# Udawane API Meta: kontener w sieci próbnej (bez portów na zewnątrz), log w $DIR/mock/mock.jsonl.
mkdir -p "$DIR/mock"; chmod 777 "$DIR/mock"; cp "$SRC/mock_meta.js" "$DIR/mock/"; : > "$DIR/mock/mock.jsonl"; chmod 666 "$DIR/mock/mock.jsonl"
docker run -d --name $T-mock --network $T -v "$DIR/mock:/log" --entrypoint node n8nio/n8n:2.45.7 /log/mock_meta.js >/dev/null
echo "krok próby 1 OK (kontenery, udawane API: $T-mock:8080)"

echo "== instalacja skryptem produkcyjnym (z udawanym API Meta, restart kopii próbnej)"
export N8N_C=$T-n8n PG_C=$T-pg PG_HOST=$T-pg KATALOG="$DIR" ZRODLA="$DIR/zrodla" HEALTH_URL=http://127.0.0.1:$PORT/healthz
IG_BEZ_POWIADOM=1 bash "$DIR/zrodla/instagram-setup.sh" --restart || { echo "BLAD: instalacja"; exit 1; }
q() { docker exec $T-pg psql -U instagram -d instagram -tAc "$1"; }
q "create table if not exists mock_log (id serial primary key, rodzaj text, obiekt text, auth text, body jsonb, czas timestamptz default now())" >/dev/null
q "update ustawienia set ig_user_id = '$IG', page_id = '5555', access_token = 'TOKEN_SYSTEMOWY_TEST',
   api_url = 'http://$T-mock:8080/mockmeta' where id = 1" >/dev/null
IG_PAGE_TOKEN=TOKEN_STRONY_TEST bash "$DIR/zrodla/instagram-tokeny.sh" || { echo "BLAD: tokeny"; exit 1; }
echo "krok próby 2 OK (instalacja)"

P=$(cat "$DIR/zrodla/ig-odbior-path.txt")
URL="http://127.0.0.1:$PORT/webhook/$P"
VT=$(q "select verify_token from ustawienia")

echo "== GET (potwierdzenie subskrypcji)"
r=$(curl -s -w ' %{http_code}' "$URL?hub.mode=subscribe&hub.verify_token=$VT&hub.challenge=1158201444")
sprawdz "dobry token -> challenge" "1158201444 200" "$r"
sprawdz "zły token -> 403" "403" "$(curl -s -o /dev/null -w '%{http_code}' "$URL?hub.mode=subscribe&hub.verify_token=zly&hub.challenge=1")"

echo "== sekrety (jak skrypt z kluczami)"
SA=$(openssl rand -hex 16); SB=$(openssl rand -hex 16)
jq -n --arg a "$SA" --arg b "$SB" '[
  {id: "igSekretAplikA01", name: "A", type: "crypto", data: {hmacSecret: $a}},
  {id: "igSekretAplikB01", name: "B", type: "crypto", data: {hmacSecret: $b}}]' > "$DIR/c.json"
docker cp "$DIR/c.json" $T-n8n:/tmp/c.json; rm -f "$DIR/c.json"
docker exec $T-n8n sh -c 'n8n import:credentials --input=/tmp/c.json; rc=$?; rm -f /tmp/c.json; exit $rc' >/dev/null 2>&1

podpisz() { printf '%s' "$1" | openssl dgst -sha256 -hmac "$2" -hex | awk '{print $NF}'; }
post() { curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -H "X-Hub-Signature-256: sha256=$(podpisz "$1" "$SB")" --data-binary "$1" "$URL"; }
# Log udawanego API (plik JSONL) -> tabela mock_log (pełne przepisanie, kolejność zachowana).
synchronizuj() {
  local b64
  b64=$(jq -s -c . "$DIR/mock/mock.jsonl" | base64 -w0)
  q "truncate mock_log restart identity; insert into mock_log (rodzaj, obiekt, auth, body)
     select e->>'rodzaj', e->>'obiekt', e->>'auth', e->'body'
       from jsonb_array_elements(convert_from(decode('$b64', 'base64'), 'UTF8')::jsonb) with ordinality x(e, n) order by n" >/dev/null
}
ile() { wc -l < "$DIR/mock/mock.jsonl" | tr -d ' '; }
# Czeka, aż wszystkie zdarzenia zostaną przetworzone i udawane API przestanie dostawać wywołania.
czekaj() {
  local poprz=-1 teraz
  for i in $(seq 1 30); do
    sleep 1
    teraz=$(ile)
    if [ "$(q "select count(*) from zdarzenia where przetworzono is null")" = 0 ] && [ "$teraz" = "$poprz" ]; then synchronizuj; return; fi
    poprz=$teraz
  done
}
kom() { # igsid username comment media tekst
  printf '{"object":"instagram","entry":[{"id":"%s","time":1,"changes":[{"field":"comments","value":{"from":{"id":"%s","username":"%s"},"media":{"id":"%s","media_product_type":"FEED"},"id":"%s","text":"%s"}}]}]}' \
    "$IG" "$1" "$2" "$4" "$3" "$5"
}
msg() { # igsid tekst mid
  printf '{"object":"instagram","entry":[{"id":"%s","time":1,"messaging":[{"sender":{"id":"%s"},"recipient":{"id":"%s"},"timestamp":1,"message":{"mid":"%s","text":"%s"}}]}]}' \
    "$IG" "$1" "$IG" "$3" "$2"
}
krok() { # opis, zdarzenie, oczekiwany przyrost wywołań API
  local przed po
  przed=$(ile)
  sprawdz "$1: HTTP 200" "200" "$(post "$2")"
  czekaj
  po=$(ile)
  sprawdz "$1: wywołań Meta +$3" "$3" "$((po - przed))"
}
ost() { q "select $1 from mock_log order by id desc limit 1 offset ${2:-0}"; }

echo "== podpis"
sprawdz "zły podpis -> 401" "401" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -H "X-Hub-Signature-256: sha256=$(podpisz '{}' zly)" --data-binary '{}' "$URL")"

echo "== S1 komentarz -> odpowiedź publiczna + wiadomość"
krok "S1" "$(kom 111 ola_k 9001 501 'Super post!')" 2
sprawdz "S1 publiczna pod komentarzem 9001" "replies|9001" "$(q "select rodzaj||'|'||obiekt from mock_log where rodzaj='replies' order by id desc limit 1")"
sprawdz "S1 publiczna = jeden z 3 tekstów" "1" "$(q "select count(*) from teksty where klucz like 'odp_%' and tresc = (select body->>'message' from mock_log where rodzaj='replies' order by id desc limit 1)")"
sprawdz "S1 wiadomość po komentarzu (comment_id)" "9001" "$(ost "body#>>'{recipient,comment_id}'")"
sprawdz "S1 treść powitania" "1" "$(q "select count(*) from teksty where klucz='powitanie' and tresc = (select body#>>'{message,text}' from mock_log order by id desc limit 1)")"
sprawdz "S1 token użytkownika systemowego" "Bearer TOKEN_SYSTEMOWY_TEST" "$(ost auth)"
sprawdz "S1 kontakt czeka" "czeka" "$(q "select stan from kontakty where igsid='111'")"

echo "== S2 ta sama osoba, ten sam post -> nic"
krok "S2" "$(kom 111 ola_k 9002 501 'jeszcze raz')" 0
echo "== S3 własny komentarz -> nic"
krok "S3" "$(kom $IG moja_firma 9003 501 'dzieki')" 0

echo "== S4 hasło w zdaniu (osoba czeka) -> sprawdzenie obserwowania + 2 wiadomości"
krok "S4" "$(msg 111 'Poprosze: START!' mid-s4)" 3
sprawdz "S4 sprawdzenie obserwowania tokenem strony" "profil|111|Bearer TOKEN_STRONY_TEST" "$(q "select rodzaj||'|'||obiekt||'|'||auth from mock_log where rodzaj='profil' order by id desc limit 1")"
sprawdz "S4 wiadomość A: link" "https://example.com/material|Pobierz materiał" "$(ost "body#>>'{message,attachment,payload,buttons,0,url}'||'|'||(body#>>'{message,attachment,payload,buttons,0,title}')" 1)"
sprawdz "S4 wiadomość A: 1 przycisk" "1" "$(ost "jsonb_array_length(body#>'{message,attachment,payload,buttons}')" 1)"
sprawdz "S4 wiadomość B: 3 stałe przyciski" "Konsultacja|Newsletter|Kanał YouTube" "$(ost "(select string_agg(b->>'title', '|') from jsonb_array_elements(body#>'{message,attachment,payload,buttons}') b)")"
sprawdz "S4 wiadomość B: odbiorca" "111" "$(ost "body#>>'{recipient,id}'")"
sprawdz "S4 kontakt obsłużony" "obsluzony" "$(q "select stan from kontakty where igsid='111'")"
sprawdz "S4 dziennik" "material|start|true" "$(q "select rodzaj||'|'||haslo||'|'||ok from wysylki order by id desc limit 1")"

echo "== S5 po materiale zwykła wiadomość -> nic"
krok "S5" "$(msg 111 'dzieki wielkie' mid-s5)" 0
echo "== S11 ponowione powiadomienie (ten sam mid) -> nic"
krok "S11" "$(msg 111 'start' mid-s4)" 0

echo "== S6 nieobserwujący"
krok "S6a" "$(kom 999 nie_obs 9004 501 'fajne')" 2
krok "S6b" "$(msg 999 'start' mid-s6)" 2
sprawdz "S6 prośba o obserwację" "1" "$(q "select count(*) from teksty where klucz='obserwuj' and tresc = (select body#>>'{message,text}' from mock_log order by id desc limit 1)")"
sprawdz "S6 kontakt dalej czeka" "czeka" "$(q "select stan from kontakty where igsid='999'")"

echo "== S7 osoba bez komentarza"
krok "S7a zdanie ze słowem start -> nic" "$(msg 222 'jak wyglada start firmy' mid-s7a)" 0
krok "S7b samo hasło (wielkie litery) -> materiał" "$(msg 222 'Start' mid-s7b)" 3

echo "== S8 nieznane hasło (maks. 2 razy)"
krok "S8a" "$(kom 333 trzeci 9005 502 'hej')" 2
krok "S8b" "$(msg 333 'xyz' mid-s8b)" 1
sprawdz "S8 nieznane: tekst + 3 stałe przyciski" "3" "$(ost "jsonb_array_length(body#>'{message,attachment,payload,buttons}')")"
sprawdz "S8 nieznane: treść" "1" "$(q "select count(*) from teksty where klucz='nieznane' and tresc = (select body#>>'{message,attachment,payload,text}' from mock_log order by id desc limit 1)")"
krok "S8c" "$(msg 333 'abc' mid-s8c)" 1
krok "S8d trzeci raz -> nic" "$(msg 333 'qqq' mid-s8d)" 0
krok "S8e polskie znaki i hasło po nieznanych -> materiał" "$(msg 333 'ok, START' mid-s8e)" 3

echo "== S9 echo własnej wiadomości -> nic"
krok "S9" "$(printf '{"object":"instagram","entry":[{"id":"%s","time":1,"messaging":[{"sender":{"id":"%s"},"recipient":{"id":"111"},"timestamp":1,"message":{"mid":"e1","text":"start","is_echo":true}}]}]}' $IG $IG)" 0

echo "== S10 błąd wysyłki Meta -> dziennik, kontakt dalej czeka"
krok "S10a" "$(kom 777 blad 9006 501 'test')" 2
krok "S10b" "$(msg 777 'start' mid-s10)" 3
sprawdz "S10 dziennik: nieudane" "material|false" "$(q "select rodzaj||'|'||ok from wysylki order by id desc limit 1")"
sprawdz "S10 dziennik: treść błędu" "1" "$(q "select count(*) from wysylki where igsid='777' and blad is not null")"
sprawdz "S10 kontakt dalej czeka" "czeka" "$(q "select stan from kontakty where igsid='777'")"
sprawdz "S10 rezerwacja materiału zwolniona" "0" "$(q "select count(*) from material_wyslany where igsid='777'")"
sprawdz "S6 rezerwacja zwolniona (nieobserwujący)" "0" "$(q "select count(*) from material_wyslany where igsid='999'")"

echo "== S12 drugie „start” tej samej osoby w ciągu 10 minut -> nic"
krok "S12" "$(msg 222 'START!' mid-s12)" 0

echo "== S13 długa wiadomość osoby czekającej (zwykła rozmowa) -> nic"
krok "S13a" "$(kom 444 pytajacy 9007 501 'ciekawe')" 2
krok "S13b" "$(msg 444 'Dzien dobry, mam pytanie o konsultacje w przyszlym tygodniu' mid-s13)" 0
sprawdz "S13 licznik nieznanych bez zmian" "0" "$(q "select nieznane from kontakty where igsid='444'")"

echo "== S14 ręczna odpowiedź właściciela (echo) -> automat milknie dla tej osoby"
krok "S14a" "$(kom 555 reczny 9008 501 'hej')" 2
krok "S14b echo ręczne" "$(printf '{"object":"instagram","entry":[{"id":"%s","time":1,"messaging":[{"sender":{"id":"%s"},"recipient":{"id":"555"},"timestamp":1,"message":{"mid":"e2","text":"Czesc, odpisze Ci zaraz","is_echo":true}}]}]}' $IG $IG)" 0
sprawdz "S14 kontakt obsłużony" "obsluzony" "$(q "select stan from kontakty where igsid='555'")"
krok "S14c krótka wiadomość -> nic (bez „nie znam hasła”)" "$(msg 555 'ok' mid-s14)" 0

echo "== S15 echo tekstu automatu nie zmienia stanu"
krok "S15a" "$(kom 666 szosty 9009 501 'hej')" 2
POW=$(q "select tresc from teksty where klucz='powitanie'")
krok "S15b echo powitania" "$(jq -c -n --arg t "$POW" --arg ig $IG '{object:"instagram",entry:[{id:$ig,time:1,messaging:[{sender:{id:$ig},recipient:{id:"666"},timestamp:1,message:{mid:"e3",text:$t,is_echo:true}}]}]}')" 0
sprawdz "S15 kontakt dalej czeka" "czeka" "$(q "select stan from kontakty where igsid='666'")"

echo "== S16 własny komentarz rozpoznany po nazwie (inne id)"
q "update ustawienia set ig_username = 'moja_firma' where id = 1" >/dev/null
krok "S16" "$(kom 888 Moja_Firma 9010 501 'dziekuje!')" 0

echo "== alarm (ig3) i dane wykonań"
# ig3 w kopii próbnej też działa co 5 minut i mógł już zgłosić S10 — dlatego sprawdzamy na własnym, świeżym wpisie.
sprawdz "nieudane wysyłki w dzienniku (tylko S10)" "1" "$(q "select count(*) from wysylki where not ok")"
q "insert into wysylki (rodzaj, ok, blad) values ('proba', false, 'udany blad')" >/dev/null
sprawdz "do zgłoszenia: świeży wpis" "t" "$(q "select ile >= 1 and rodzaje like '%proba%' from do_zgloszenia()")"
sprawdz "drugi raz: nic do zgłoszenia" "" "$(q "select ile from do_zgloszenia()")"
sprawdz "token nie trafia do danych n8n" "0" "$(docker exec $T-n8n sh -c 'grep -c TOKEN_SYSTEMOWY_TEST /home/node/.n8n/database.sqlite || true')"

echo "== baza"
sprawdz "wszystkie zdarzenia przetworzone" "0" "$(q "select count(*) from zdarzenia where przetworzono is null")"
sprawdz "porządki działają" "1" "$(q "select count(*) from (select porzadki()) x")"

echo "== wynik: błędów $BLEDY"
[ "$BLEDY" = 0 ] && echo "PROBA OK" || echo "PROBA NIEUDANA"
if [ "$BLEDY" != 0 ]; then
  echo "--- mock_log"; q "select id, rodzaj, obiekt, left(body::text, 160) from mock_log order by id"
  echo "--- wysylki"; q "select * from wysylki order by id"
  echo "--- mock (kontener)"; docker logs $T-mock 2>&1 | tail -5
  echo "--- logi n8n"; docker logs $T-n8n 2>&1 | grep -iE "error|fail|problem" | grep -viE "deprecat|python|localstorage" | tail -20
fi
