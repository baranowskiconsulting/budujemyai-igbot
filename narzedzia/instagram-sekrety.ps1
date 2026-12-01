# =====================================================================
#  Okno samo zapyta o kazda wartosc. Sekretow NIE wpisuj do tego pliku.
#  Uruchom:  powershell -ExecutionPolicy Bypass -File narzedzia\instagram-sekrety.ps1
#
#  JEDYNA czesc do edycji to blok KONFIGURACJA ponizej (ustawia go Claude
#  albo Ty raz, przy wdrozeniu). Reszty pliku nie zmieniaj.
# =====================================================================
# Instagram (komentarz -> wiadomosc z linkiem): klucze Meta zapisywane na serwerze z n8n
# bez wklejania ich do rozmowy z Claude.
#   1 = sekrety aplikacji (A: nieuzywany przy "Unified login", B: klucz tajny aplikacji Meta) -> zaszyfrowane poswiadczenia n8n
#   2 = token dostepu (uzytkownik systemowy) -> baza "instagram" (Meta sprawdza go przed zapisem) + poswiadczenia n8n
#   3 = adres i token weryfikacyjny do sekcji Webhooks w Meta (do schowka)
# Plik celowo bez polskich znakow (PowerShell 5.1 psuje je w skryptach bez BOM).
param([switch]$Proba)

# ---------------------------- KONFIGURACJA ----------------------------
# Klucz SSH do serwera z n8n i adres logowania (uzytkownik@host).
$klucz = "$env:USERPROFILE\.ssh\id_ed25519"
$serwer = 'uzytkownik@twoj-serwer'
# Folder z plikami n8n na serwerze (ten sam, co KATALOG w instagram-setup.sh) i nazwy kontenerow.
$katalogZdalny = '~/apps/n8n'
$kontenerN8n = 'n8n'
$kontenerPg = 'n8n-postgres'
# Publiczny adres n8n (bez ukosnika na koncu); Meta wysyla powiadomienia na <adres>/webhook/...
$adresN8n = 'https://n8n.example.com'
# -------------------------- KONIEC KONFIGURACJI -----------------------

$ErrorActionPreference = 'Stop'
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)

# Wstawia konfiguracje do skryptow zdalnych (wartosci z bloku powyzej, bez sekretow).
function Wstaw([string]$s) {
    return $s.Replace('__KATALOG__', $katalogZdalny).Replace('__N8N_C__', $kontenerN8n).Replace('__PG_C__', $kontenerPg).Replace('__ADRES__', $adresN8n)
}

function Uruchom-Zdalnie([string]$skrypt, [string]$wejscie) {
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((Wstaw $skrypt).Replace("`r", '')))
    $polecenie = "bash <(echo $b64 | base64 -d)"
    # Out-Host: wynik serwera idzie na ekran, a funkcja zwraca tylko kod wyjscia.
    if ($wejscie -ne '') { $wejscie | & ssh -i $klucz -o ConnectTimeout=15 -o BatchMode=yes $serwer $polecenie | Out-Host }
    else { & ssh -i $klucz -o ConnectTimeout=15 -o BatchMode=yes $serwer $polecenie | Out-Host }
    return $LASTEXITCODE
}

function Uruchom-Zdalnie-Wynik([string]$skrypt) {
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((Wstaw $skrypt).Replace("`r", '')))
    return & ssh -i $klucz -o ConnectTimeout=15 -o BatchMode=yes $serwer "bash <(echo $b64 | base64 -d)"
}

function Czytaj-Tajne([string]$pytanie) {
    $b = Read-Host $pytanie -AsSecureString
    try { $Host.UI.RawUI.FlushInputBuffer() } catch { }
    $w = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($b)
    try { return ([Runtime.InteropServices.Marshal]::PtrToStringBSTR($w)).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($w) }
}

# Czysci biezacy schowek. Uwaga: historia schowka Windows (Win+V) moze pamietac wklejone wartosci.
function Wyczysc-Schowek { try { cmd /c "echo off | clip" } catch { } }

# --- skrypty zdalne (wartosci ida osobno, potokiem; nigdy w argumentach polecen) ---
$zdalnySekrety = @'
set -eu
umask 077
cd __KATALOG__
IFS= read -r a || true
IFS= read -r b || true
a="$(printf '%s' "$a" | LC_ALL=C tr -cd '0-9a-fA-F')"
b="$(printf '%s' "$b" | LC_ALL=C tr -cd '0-9a-fA-F')"
if [ -z "$a$b" ]; then echo "Nic do zapisania."; exit 0; fi
IG_A="$a" IG_B="$b" jq -n '[env.IG_A, env.IG_B] as [$a, $b] | [
  (if $a != "" then {id: "igSekretAplikA01", name: "Instagram \u2014 sekret A (nieuzywany)", type: "crypto", data: {hmacSecret: $a}} else empty end),
  (if $b != "" then {id: "igSekretAplikB01", name: "Instagram \u2014 sekret B (aplikacja Meta)", type: "crypto", data: {hmacSecret: $b}} else empty end)
]' > cred-ig-s.json
docker cp cred-ig-s.json __N8N_C__:/tmp/cred-ig-s.json
rm -f cred-ig-s.json
docker exec __N8N_C__ sh -c 'n8n import:credentials --input=/tmp/cred-ig-s.json >/dev/null 2>&1; rc=$?; rm -f /tmp/cred-ig-s.json; exit $rc'
echo "Zapisano w n8n: sekret A ${#a} znakow, sekret B ${#b} znakow (0 = bez zmian)."
'@

$zdalnyToken = @'
set -eu
IFS= read -r t || true
t="$(printf '%s' "$t" | LC_ALL=C tr -cd 'A-Za-z0-9_.-')"
if [ "${#t}" -lt 50 ]; then echo "BLAD: token za krotki (${#t} znakow). Nic nie zapisano."; exit 1; fi
api="$(docker exec __PG_C__ psql -U instagram -d instagram -tAc "select api_url from ustawienia where id = 1")"
odp="$(printf 'header = "Authorization: Bearer %s"\n' "$t" | curl -s --max-time 20 -K - "$api/me/assigned_instagram_accounts?fields=id,username" || true)"
ile="$(printf '%s' "$odp" | jq -r '.data | length' 2>/dev/null || echo 0)"
pid=""
if [ "$ile" = "0" ]; then
  # Token uzytkownika systemowego z ustawien firmy: konto Instagram przez strone (/me/accounts).
  surowa="$(printf 'header = "Authorization: Bearer %s"\n' "$t" | curl -s --max-time 20 -K - "$api/me/accounts?fields=id,name,instagram_business_account%7Bid,username%7D" || true)"
  if printf '%s' "$surowa" | jq -e '.data' >/dev/null 2>&1; then
    odp="$(printf '%s' "$surowa" | jq -c '{data: [.data[] | select(.instagram_business_account) | {id: .instagram_business_account.id, username: .instagram_business_account.username, page: .id}]}')"
  else
    odp="$surowa"
  fi
  ile="$(printf '%s' "$odp" | jq -r '.data | length' 2>/dev/null || echo 0)"
  pid="$(printf '%s' "$odp" | jq -r '.data[0].page // empty' 2>/dev/null || true)"
fi
if [ "$ile" -gt 1 ] 2>/dev/null; then
  echo "BLAD: token widzi kilka kont Instagram: $(printf '%s' "$odp" | jq -r '[.data[].username] | join(", ")'). Przypisz uzytkownikowi systemowemu tylko jedno konto. Nic nie zapisano."
  exit 1
fi
uid="$(printf '%s' "$odp" | jq -r '.data[0].id // empty' 2>/dev/null || true)"
un="$(printf '%s' "$odp" | jq -r '.data[0].username // empty' 2>/dev/null || true)"
if [ -z "$uid" ]; then
  echo "BLAD: Meta nie przyjela tokenu albo nie widzi konta Instagram (czy konto jest polaczone ze strona?). Nic nie zapisano."
  printf '%s' "$odp" | jq -c '.error | {message, type, code}' 2>/dev/null || printf '%s\n' "$odp" | head -c 300
  exit 1
fi
if ! [[ "$uid" =~ ^[0-9]{5,30}$ ]] || ! [[ "$un" =~ ^[A-Za-z0-9._]{1,40}$ ]]; then echo "BLAD: dziwne dane konta. Nic nie zapisano."; exit 1; fi
if [ -n "$pid" ] && ! [[ "$pid" =~ ^[0-9]{5,30}$ ]]; then pid=""; fi
printf "update ustawienia set access_token = '%s', ig_user_id = '%s', ig_username = '%s', page_id = coalesce(NULLIF('%s', ''), page_id), token_zapisano = now(), token_wygasa = NULL where id = 1;\n" "$t" "$uid" "$un" "$pid" \
  | docker exec -i __PG_C__ psql -q -v ON_ERROR_STOP=1 -U instagram -d instagram
echo "Zapisano token konta @$un (dlugosc ${#t}). Token bez terminu waznosci."
# Nowy token od razu do n8n (zaszyfrowane poswiadczenia uzywane przez automat), bez restartu.
if [ -f __KATALOG__/zrodla/instagram-tokeny.sh ]; then
  N8N_C=__N8N_C__ PG_C=__PG_C__ KATALOG=__KATALOG__ bash __KATALOG__/zrodla/instagram-tokeny.sh
fi
'@

$zdalnyAdres = @'
set -eu
echo "__ADRES__/webhook/$(cat __KATALOG__/zrodla/ig-odbior-path.txt)"
docker exec __PG_C__ psql -U instagram -d instagram -tAc "select verify_token from ustawienia where id = 1"
'@

function Krok-Sekrety {
    Write-Host ''
    Write-Host '--- Sekrety aplikacji ---' -ForegroundColor Cyan
    Write-Host 'A: przy "Unified login" nie ma osobnego sekretu Instagrama -> nacisnij sam Enter.'
    Write-Host 'B: Meta for Developers -> Twoja aplikacja -> App settings -> Basic (Podstawowe) -> App secret (Wyswietl).'
    Write-Host 'Wklejasz prawym przyciskiem myszy (albo Ctrl+V); znaki nie beda widoczne. Sam Enter = pomin.'
    $a = Czytaj-Tajne 'Sekret A (pomin Enterem)'
    $b = Czytaj-Tajne 'Sekret B (App secret)'
    Wyczysc-Schowek
    foreach ($s in @($a, $b)) {
        if ($s -ne '' -and $s -notmatch '^[0-9a-fA-F]{32}$') {
            Write-Host 'To nie wyglada na sekret (powinno byc 32 znaki: cyfry i litery a-f). Nic nie zapisano.' -ForegroundColor Red
            return
        }
    }
    $rc = Uruchom-Zdalnie $zdalnySekrety ($a + "`n" + $b)
    $a = $null; $b = $null
    if ($rc -ne 0) { Write-Host 'Zapis sie nie udal (czy jest polaczenie z serwerem?).' -ForegroundColor Red }
    else { Write-Host 'Gotowe.' -ForegroundColor Green }
}

function Krok-Token {
    Write-Host ''
    Write-Host '--- Token dostepu ---' -ForegroundColor Cyan
    Write-Host 'business.facebook.com/settings -> Uzytkownicy -> Uzytkownicy systemowi -> Twoj uzytkownik -> Wygeneruj token'
    Write-Host '-> Twoja aplikacja, waznosc: nigdy -> uprawnienia wg Claude -> skopiuj token (Meta pokazuje go tylko raz).'
    Write-Host 'Wklejasz prawym przyciskiem myszy (albo Ctrl+V); znaki nie beda widoczne.'
    $t = Czytaj-Tajne 'Token'
    Wyczysc-Schowek
    if ($t -notmatch '^[A-Za-z0-9_.-]{50,}$') {
        Write-Host 'To nie wyglada na token (za krotki albo ma odstep). Nic nie zapisano.' -ForegroundColor Red
        return
    }
    Write-Host 'Sprawdzam token w Meta i zapisuje...'
    $rc = Uruchom-Zdalnie $zdalnyToken $t
    $t = $null
    if ($rc -eq 0) { Write-Host 'Gotowe.' -ForegroundColor Green }
}

function Krok-Adres {
    Write-Host ''
    Write-Host '--- Adres do sekcji Webhooks w Meta ---' -ForegroundColor Cyan
    $w = @(Uruchom-Zdalnie-Wynik $zdalnyAdres)
    if ($w.Count -lt 2) { Write-Host 'Nie udalo sie odczytac adresu (czy jest polaczenie z serwerem i czy instalacja przeszla?).' -ForegroundColor Red; return }
    Set-Clipboard -Value $w[0].Trim()
    Write-Host 'Callback URL jest w schowku. Wklej go w Meta w pole "Callback URL".' -ForegroundColor Yellow
    Read-Host 'Nacisnij Enter, gdy wkleisz'
    Set-Clipboard -Value $w[1].Trim()
    Write-Host 'Token weryfikacyjny jest w schowku. Wklej go w pole "Verify token" i kliknij "Verify and save".' -ForegroundColor Yellow
    Read-Host 'Nacisnij Enter, gdy wkleisz'
    Wyczysc-Schowek
    Write-Host 'Schowek wyczyszczony.' -ForegroundColor Green
}

try {
    if ($Proba) {
        # Proba dla Claude'a: drogi bez okna i bez prawdziwych danych (udawany token Meta odrzuci).
        # Sekretow proba nie zapisuje: nadpisalaby prawdziwe, wpisane przez wlasciciela.
        Write-Host '[proba] token udawany (ma byc BLAD):'; $rc = Uruchom-Zdalnie $zdalnyToken ('IGAAproba' + ('x' * 60)); Write-Host "kod $rc"
        Write-Host '[proba] adres:'; $w = @(Uruchom-Zdalnie-Wynik $zdalnyAdres); Write-Host "linii $($w.Count), adres zaczyna sie od: $($w[0].Substring(0, [Math]::Min(30, $w[0].Length)))"
        exit 0
    }
    Write-Host ''
    Write-Host '=== Instagram: klucze Meta na serwerze ===' -ForegroundColor Cyan
    Write-Host 'Sekrety wpisujesz tylko w tym oknie, nigdy do pliku ani do czatu.'
    while ($true) {
        Write-Host ''
        Write-Host '1 - sekrety aplikacji (A i B)'
        Write-Host '2 - token dostepu (uzytkownik systemowy)'
        Write-Host '3 - adres i token weryfikacyjny do sekcji Webhooks w Meta'
        Write-Host 'K - koniec'
        $wybor = (Read-Host 'Wybierz').Trim().ToUpper()
        if ($wybor -eq '1') { Krok-Sekrety }
        elseif ($wybor -eq '2') { Krok-Token }
        elseif ($wybor -eq '3') { Krok-Adres }
        elseif ($wybor -eq 'K') { break }
    }
    Write-Host 'Koniec. Napisz Claude w rozmowie, co zrobiles, i zamknij to okno.' -ForegroundColor Green
    Read-Host 'Nacisnij Enter'
}
catch {
    Write-Host "Blad: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Nic wiecej nie zostalo zmienione. Zrob zrzut tego okna i napisz Claude.'
    Read-Host 'Nacisnij Enter'
}
