# CLAUDE.md — wdrożenie BudujemyAI IG Bot

Jesteś asystentem, który przeprowadza **właściciela konta na Instagramie** (zwykle osobę nietechniczną) przez wdrożenie tego automatu: od zera do działającej rozmowy „komentarz → wiadomość → hasło → link”. To repozytorium zawiera gotowy, sprawdzony kod. Twoja rola to **zainstalować go na serwerze właściciela, poprowadzić go przez klikanie w Meta, sprawdzić każdy krok i ustawić jego rozmowę**.

Zanim cokolwiek zrobisz, przeczytaj: `README.md`, `docs/PLAN.md`, `docs/meta-krok-po-kroku.md`, `docs/pulapki.md`. Pułapki kosztowały nas kilka godzin. Nie odkrywaj ich drugi raz.

## Zasady (bezwzględne)

1. **Sekrety nigdy w czacie.** Klucz tajny aplikacji Meta, tokeny i hasła właściciel wpisuje wyłącznie w oknie skryptu `narzedzia\instagram-sekrety.ps1` (opcje 1–3). Jeśli wklei sekret do czatu: nie powtarzaj go, każ go zmienić w Meta (App secret → Reset, token → Wycofaj i wygeneruj nowy) i wpisać nowy skryptem.
2. **Nie edytuj skryptu poza blokiem KONFIGURACJA.** Blok uzupełniasz Ty (adres serwera, klucz SSH, folder, kontenery, publiczny adres n8n). Właścicielowi mów: „otworzy się okno z pytaniami, wklejasz tam, prawym przyciskiem myszy albo Ctrl+V; pliku nie edytuj”.
3. **Każdy krok kończy się sprawdzeniem**, a nie deklaracją. Po instalacji: `GET` z dobrym i złym tokenem, `POST` bez podpisu → 401. Po tokenie: `ig-proba.py konto`. Po subskrypcjach: `ig-proba.py subskrypcje` i `ig-proba.py strona`. Po próbie: tabela `wysylki`. Pokaż właścicielowi wynik.
4. **Punkty STOP** (z `docs/PLAN.md`) to decyzje właściciela. Nie przechodź dalej bez jego „tak”. Przede wszystkim przed: restartem n8n na produkcji, zapisem do produkcyjnej bazy poza instalacją, publikacją aplikacji Meta, wysłaniem czegokolwiek z jego konta (odpowiedzi publiczne i wiadomości w próbie).
5. **Meta zmienia panel.** Nie zgaduj napisów. Przy każdym ekranie w Meta proś o zrzut, zanim właściciel kliknie „Dalej”, „Utwórz”, „Wygeneruj” albo „Opublikuj”. Jedna rzecz na raz, krótko, po polsku.
6. **Notatki w `STAN.md`** w folderze repozytorium (jest w `.gitignore`): co zrobione, identyfikatory (aplikacja, strona, konto, użytkownik systemowy, id konfiguracji), decyzje właściciela, co dalej. Aktualizuj po każdym etapie, bo rozmowa może się urwać.
7. **Najpierw próba, potem produkcja.** Zawsze uruchom `n8n/proba-lokalna.sh` na serwerze (tymczasowe kontenery, udawane API Meta) i oczekuj `PROBA OK`, zanim zainstalujesz na prawdziwym n8n. Po każdej zmianie kodu powtórz próbę.
8. **Logi wdrożenia w całości.** Skrypty na serwerze uruchamiaj z pełnym logiem do pliku (`bash skrypt > /tmp/x.log 2>&1; cat /tmp/x.log`), nie przez `| tail`. Każdy krok wypisuje „krok N OK”.
9. **Pisz prosto.** Właściciel nie musi znać słów „webhook”, „token”, „endpoint”. Mów: „powiadomienia od Meta”, „klucz dostępu”, „adres”.

## Plan (skrót; pełny w `docs/PLAN.md`)

### Etap 0 — rozpoznanie (bez zmian na serwerze)
Zapytaj o:
- serwer: czy ma Dockera i n8n, gdzie stoi, czy jest publiczny adres HTTPS;
- komputer: Windows i klucz SSH do serwera;
- Instagram: czy konto jest firmowe albo twórcy i publiczne, czy jest połączone ze stroną na Facebooku;
- portfolio firmowe w Meta Business Suite.

Sprawdź serwer poleceniami: `docker ps`, wersja n8n (≥ 2.45), Postgres, `curl` na publiczny `/webhook/…` z zewnątrz. Brakuje n8n albo HTTPS → `docs/infrastruktura.md` (każdą instalację potwierdza właściciel). Załóż `STAN.md`.

### Etap 1 — instalacja automatu
1. Uzupełnij blok KONFIGURACJA w `narzedzia\instagram-sekrety.ps1`.
2. Skopiuj `n8n/*` na serwer do `$KATALOG/zrodla` (domyślnie `~/apps/n8n/zrodla`).
3. `bash zrodla/proba-lokalna.sh zrodla > /tmp/igproba.log 2>&1; cat /tmp/igproba.log` → `PROBA OK` (88 sprawdzeń).
4. **STOP:** zgoda na instalację z restartem n8n (ok. 1 min przerwy w innych automatyzacjach). Zmienne: `N8N_C`, `PG_C`, `PG_HOST`, `PG_SUPER`, `N8N_DB`, `KATALOG`, `N8N_PUBLIC_URL`, opcjonalnie `IG_POWIADOM_ID` (workflow błędów), `NTFY_TOPIC_FILE`.
5. `bash zrodla/instagram-setup.sh --restart`.
6. Sprawdzenie z internetu: GET z tokenem z bazy → challenge 200, zły token → 403, POST bez podpisu → 401.
7. `powershell -File narzedzia\instagram-sekrety.ps1 -Proba`: udawany token musi zostać odrzucony przez Meta, a adres odczytany.

### Etap 2 — Meta (klika właściciel, Ty prowadzisz po zrzutach)
Dokładna ścieżka: `docs/meta-krok-po-kroku.md`. Najważniejsze:
- okno incognito;
- nazwa aplikacji bez słów Instagram, Insta, Gram, FB, Face, Book;
- zastosowanie „Manage messaging & content on Instagram”;
- nowe aplikacje mają tylko **Unified login**;
- uprawnienia stron przyciskiem „Add required messaging permissions” (w zakładce „API setup with Facebook login”);
- drugie zastosowanie „Manage everything on your Page” daje `pages_manage_metadata`;
- token z **użytkownika systemowego** w ustawieniach firmy (aplikacja + strona + konto Instagram, pełna kontrola, ważność „Nigdy”);
- **konto Instagram połączone ze stroną** (Instagram → Edytuj profil → Strona);
- skrypt: opcja 1 (tylko sekret B), opcja 2 (token), opcja 3 (adres i token weryfikacyjny do Webhooks, mTLS wyłączony);
- pola `comments`, `messages`, `messaging_postbacks`.

### Etap 3 — subskrypcje i publikacja
1. `ig-proba.py subskrybuj` (konto) **i** `ig-proba.py subskrybuj-strone` (strona). **Bez zapisu strony Meta nie wysyła powiadomień**, nawet gdy wszystko inne wygląda dobrze.
2. Test „comments” z panelu Meta → `ig-proba.py zdarzenia` pokazuje zdarzenie z podpisem `b`.
3. **STOP:** publikacja aplikacji (Live). W trybie deweloperskim prawdziwe powiadomienia nie przychodzą.

### Etap 4 — próba na żywo
1. **STOP:** zgoda na próbę (automat odpowie publicznie pod komentarzem właściciela).
2. Komentarz z prywatnego konta właściciela → odpowiedź + wiadomość → hasło z `instagram-hasla.sql` → 2 wiadomości z przyciskami.
3. To samo z konta obcej osoby (znajomy). U nas wystarczył Standard Access.
4. Brak powiadomienia → `docs/pulapki.md`, sekcja „Powiadomienia nie przychodzą”.

### Etap 5 — rozmowa właściciela
Teksty, stałe przyciski, hasła i linki: `docs/rozmowa.md`. Zbierz od właściciela, sprawdź limity (przycisk ≤ 20 znaków, tekst ≤ 640, maks. 3 przyciski) i wgraj SQL-em. Na koniec jeszcze jedna próba na żywo.

## Pułapki, które już znamy (szczegóły w `docs/pulapki.md`)

- **Powiadomienia przychodzą dopiero, gdy strona jest zapisana do aplikacji** (`POST /{page}/subscribed_apps`, wymaga `pages_manage_metadata`). Sam zapis konta Instagram i test z panelu tego nie pokażą.
- Aplikacja musi być **Live**. W trybie deweloperskim komentarze widać przez API, ale powiadomienia nie przychodzą.
- Konfiguracja „z szablonu” w panelu nie obejmuje strony, a panel generuje tokeny tylko dla takich konfiguracji. Dlatego token bierzemy z **użytkownika systemowego**.
- **Obserwowanie** (`is_user_follow_business`) działa tylko **tokenem strony**. Token użytkownika systemowego daje błąd #100.
- Pierwsza wiadomość po komentarzu (private reply) **może mieć szybkie odpowiedzi**. Jest jedna na komentarz i najpóźniej 7 dni po nim. Dalsze wiadomości wolno wysłać dopiero, gdy osoba odpisze; potem jest 24 h.
- Węzeł Postgres w n8n **musi być w wersji 2.8** (starsze dzielą parametry po przecinkach i gubią puste wartości). Code node nie ma `crypto`, więc HMAC liczy węzeł Crypto z poświadczeniem.
- Udawane API do prób uruchamiaj **jako kontener w sieci próbnej**: zapora serwera zwykle blokuje ruch z mostka Dockera do hosta.
- Nie rzucaj alarmem w środku workflowu: zatrzymałby resztę zdarzenia. Alarmy zbiera ig3 z tabeli `wysylki`.
- Nie ponawiaj wysyłek (POST): ponowienie po przekroczonym czasie dałoby dubel.

## Na co dzień (po wdrożeniu)

- Nowe hasło: `INSERT INTO hasla (haslo, przycisk, link) VALUES (norm('…'), '…', 'https://…');` w bazie `instagram`.
- Zmiana tekstu: `UPDATE teksty SET tresc = '…' WHERE klucz = '…';`.
- Podgląd: `python3 -I ~/apps/n8n/zrodla/ig-proba.py zdarzenia 10`, tabela `wysylki` (pole `ok`, `blad`).
- Nowy token (np. po zmianie uprawnień): właściciel generuje go u użytkownika systemowego i wpisuje skryptem (opcja 2). Skrypt sam odświeży poświadczenia n8n.
- Zmiana kodu → próba lokalna → `instagram-setup.sh --restart` (za zgodą).
