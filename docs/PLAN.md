# Plan wdrożenia

Etapy w kolejności. Przy każdym jest napisane, kto co robi, i gdzie jest **STOP**, czyli decyzja właściciela. Realny czas przy gotowym n8n: jeden wieczór (ok. 2–3 godziny, z czego większość to klikanie w Meta).

## Etap 0 — rozpoznanie (bez zmian)

| Kto | Co |
|---|---|
| Claude | Pyta o serwer, n8n, adres HTTPS, Windows i klucz SSH, typ konta Instagram, stronę FB, portfolio firmowe. |
| Claude | Sprawdza serwer poleceniami: `docker ps`, wersja n8n, Postgres, publiczny `/webhook/…`. |
| Claude | Zakłada `STAN.md` (prywatne notatki z wdrożenia, poza repozytorium). |

Brakuje n8n albo HTTPS: najpierw `docs/infrastruktura.md`.

**STOP 0:** właściciel potwierdza, że chce wdrażać na tym serwerze i na tym koncie.

## Etap 1 — instalacja automatu na serwerze

| Kto | Co | Sprawdzenie |
|---|---|---|
| Claude | Uzupełnia blok KONFIGURACJA w `narzedzia/instagram-sekrety.ps1`. | Parser PowerShella: 0 błędów, plik bez polskich znaków. |
| Claude | Kopiuje `n8n/*` na serwer do `~/apps/n8n/zrodla`. | `ls` |
| Claude | Próba na tymczasowych kontenerach: `proba-lokalna.sh`. | `PROBA OK` (88 sprawdzeń) |
| **STOP 1** | Właściciel zgadza się na instalację z restartem n8n (ok. 1 min przerwy w innych automatyzacjach). | |
| Claude | `instagram-setup.sh --restart` z pełnym logiem. | Linie „krok 1–5 OK”, 3 workflowy aktywne. |
| Claude | Sprawdzenie z internetu. | GET z tokenem 200 / zły 403; POST bez podpisu 401. |
| Claude | `instagram-sekrety.ps1 -Proba` | Meta odrzuca udawany token; adres się czyta. |

## Etap 2 — aplikacja w Meta

Klika właściciel, Claude prowadzi po zrzutach ekranu. Dokładna ścieżka: `docs/meta-krok-po-kroku.md`.

1. Instagram: konto firmowe albo twórcy, publiczne, dostęp do wiadomości włączony, **połączone ze stroną**.
2. Aplikacja w Meta for Developers (zastosowanie Instagram, Unified login).
3. Uprawnienia stron i drugie zastosowanie (strona) dla `pages_manage_metadata`.
4. Konto Instagram dodane do portfolio firmowego.
5. Użytkownik systemowy z aplikacją, stroną i kontem Instagram; token bez terminu.
6. Skrypt: opcja 1 (klucz tajny aplikacji jako sekret B), opcja 2 (token), opcja 3 (adres i token weryfikacyjny w sekcji Webhooks).

Sprawdzenia: `ig-proba.py konto` pokazuje konto; weryfikacja Meta w n8n ma status „success”.

## Etap 3 — subskrypcje i publikacja

| Kto | Co | Sprawdzenie |
|---|---|---|
| Właściciel | Pola `comments`, `messages`, `messaging_postbacks` w sekcji Webhooks. | |
| Claude | `ig-proba.py subskrybuj` i `ig-proba.py subskrybuj-strone`. | `subskrypcje` i `strona` pokazują aplikację. |
| Właściciel | Test „comments” z panelu Meta. | `ig-proba.py zdarzenia`: zdarzenie z podpisem `b`. |
| **STOP 3** | Publikacja aplikacji (Live). | Panel: „Aplikacja została opublikowana”. |

## Etap 4 — próba na żywo

**STOP 4:** zgoda na odpowiedzi automatu pod komentarzami w próbie.

1. Komentarz z prywatnego konta właściciela → odpowiedź pod komentarzem i wiadomość.
2. Hasło z `instagram-hasla.sql` w wiadomości → 2 wiadomości z przyciskami.
3. To samo z konta obcej osoby.
4. Tabela `wysylki`: wszystkie wpisy `ok = true`.

## Etap 5 — rozmowa właściciela

Teksty, 3 stałe przyciski, pierwsze hasła i linki (`docs/rozmowa.md`). Wgranie SQL-em, potem jeszcze jedna próba na żywo.

**STOP 5:** właściciel akceptuje wygląd rozmowy na telefonie.

## Etap 6 — utrzymanie

- Alarmy: ig3 co 5 minut zgłasza nieudane wysyłki do workflowu błędów (`IG_POWIADOM_ID`), jeśli jest ustawiony.
- Kopie: dopisz bazę `instagram` do kopii zapasowych Postgresa.
- Porządki: dane osób są usuwane po 12 miesiącach (ig3, codziennie 04:40).
- Zmiany kodu: próba lokalna → instalacja z restartem za zgodą.
