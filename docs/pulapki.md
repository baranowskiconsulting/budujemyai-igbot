# Pułapki, na które trafiliśmy

Każda z nich kosztowała nas od kilkunastu minut do godziny. Opis: co widać, dlaczego tak jest i co robić.

## Meta

### Powiadomienia nie przychodzą (najważniejsze)
- **Objaw:** komentarz jest widoczny przez API (`/{ig}/media` → `/comments`), test z panelu Meta przychodzi, ale prawdziwe komentarze i wiadomości nie dochodzą do n8n.
- **Przyczyna 1:** aplikacja jest w trybie deweloperskim. Prawdziwe powiadomienia przychodzą dopiero po publikacji (Live).
- **Przyczyna 2:** do aplikacji jest zapisane konto Instagram (`/{ig}/subscribed_apps`), ale **nie strona** na Facebooku. U nas powiadomienia ruszyły w minutę po `POST /{page}/subscribed_apps?subscribed_fields=feed` (tokenem strony). Wymaga to uprawnienia `pages_manage_metadata` z zastosowania „Manage everything on your Page”. Sprawdzenie: `ig-proba.py strona`.
- **Przyczyna 3:** konto Instagram nie jest połączone ze stroną (`/me/accounts` nie pokazuje `instagram_business_account`). Naprawa: Instagram → Edytuj profil → Strona.

### Nowe aplikacje mają tylko „Unified login”
Panel pisze: *„API setup with Instagram login is not available for newer apps”*. Działa `graph.facebook.com`, nie `graph.instagram.com`, a `/me` zwraca użytkownika systemowego, nie konto. Konto bierzemy z `/me/assigned_instagram_accounts` albo przez stronę (`/me/accounts?fields=instagram_business_account`).

### Nazwa aplikacji
Meta odrzuca nazwy ze swoimi markami i ich fragmentami: *Instagram, Insta, Gram, FB, Face, Book*. Uwaga na „gram” w „Program”.

### Konfiguracja z szablonu nie ma strony
„Create from template” daje konfigurację tylko z kontami Instagram, a panel generuje tokeny tylko dla konfiguracji z szablonu. Własna konfiguracja (Facebook Login for Business → Configurations) może mieć stronę, ale panel jej nie pokaże. Dlatego token bierzemy od **użytkownika systemowego** w ustawieniach firmy.

### Kreator konfiguracji pokazuje tylko dodane uprawnienia
Brak `pages_*` na liście oznacza, że trzeba je najpierw dodać do aplikacji: przycisk „Add required messaging permissions” w zakładce „API setup with Facebook login”.

### Instagrama nie ma przy przypisywaniu zasobów
Konto najpierw dodaj do portfolio (Konta → Konta na Instagramie → Dodaj). Okienko przypisywania trzeba zamknąć i odświeżyć stronę (F5), bo pamięta stan sprzed dodania.

### Logowanie na złe konto
Przy „Add account” i logowaniu Instagrama przeglądarka bierze konto, na którym jest zalogowana. Wszystko rób w oknie incognito. Stroną FB zarządza się z prywatnego profilu Facebook, i tak ma być.

### Sprawdzanie obserwowania
`GET /{igsid}?fields=is_user_follow_business` działa tylko **tokenem strony** (pobierany przez `GET /{page}?fields=access_token`). Token użytkownika systemowego daje błąd #100 *„The page is not linked to an Instagram account…”*.

### Zasady wiadomości
- **Private reply** (pierwsza wiadomość po komentarzu, `recipient: {comment_id}`): jedna na komentarz, najpóźniej 7 dni po nim. **Może mieć szybkie odpowiedzi** (sprawdzone).
- Każda kolejna wiadomość jest dozwolona dopiero, gdy osoba odpisze; potem masz **24 h**. Dlatego w tej rozmowie hasło wpisuje się w wiadomości: osoba sama otwiera okno 24 h.
- Szablon z przyciskami (button template): maks. **3 przyciski**, napis maks. **20 znaków**, tekst maks. **640 znaków**. Stąd dwie wiadomości: materiał (1 przycisk) i stałe (3 przyciski).
- Szybkie odpowiedzi (quick replies) widać tylko w aplikacji na telefonie.
- `from.id` komentarza to ten sam identyfikator, który przychodzi jako nadawca wiadomości. Dzięki temu da się powiązać komentarz z rozmową.

### Standard Access wystarcza
W naszym teście automat odpowiedział także obcej osobie bez roli w aplikacji, bez przeglądu aplikacji i bez weryfikacji firmy. Dokumentacja Meta miejscami twierdzi inaczej, więc sprawdź u siebie (Etap 4 planu).

## Rozmowa (żeby automat nie przeszkadzał)

- **Długie wiadomości to zwykła rozmowa.** Hasło w zdaniu rozpoznajemy tylko w wiadomości do 6 słów, a „nie znam hasła” wysyłamy tylko na krótkie (≤ 3 słowa, ≤ 30 znaków). Bez tego osoba, która skomentowała post i potem napisała pytanie, dostawała „nie znam hasła”.
- **Ręczna odpowiedź właściciela wyłącza automat dla tej osoby.** Echo (`is_echo`) z tekstem spoza tabeli `teksty` → kontakt „obsłużony”.
- **Echa automatu** (jego własne wiadomości) nie zmieniają stanu: ich tekst jest w `teksty`.
- **Własne komentarze**: pomijamy po id konta, id wpisu i nazwie konta (odpowiedzi właściciela pod komentarzami też przychodzą jako komentarze).
- **Dubli nie ma:** komentarz tej osoby pod tym postem tylko raz (`komentarze`), ta sama wiadomość tylko raz (`mid`), ten sam materiał najwyżej raz na 10 minut (`material_wyslany`, zwalniany, gdy nie poszedł).
- **Wysyłek nie ponawiamy:** ponowienie po przekroczonym czasie mogłoby wysłać wiadomość drugi raz.

## n8n i próby

- **Węzeł Postgres < 2.8** dzieli parametry po przecinkach i gubi puste wartości. Używaj 2.8.
- **Alarm rzucony w środku workflowu** zatrzymuje pozostałe gałęzie: n8n v1 wykonuje je po kolei. Dlatego ig2 tylko zapisuje wynik do `wysylki`, a ig3 co 5 minut zgłasza nieudane.
- **Udawane API na hoście jest niewidoczne z kontenera**: zapora zwykle blokuje ruch z mostka Dockera do hosta. `mock_meta.js` działa jako kontener w sieci próbnej (obraz n8n, sam Node).
- **Sekrety poza argumentami poleceń:** do `jq` przez zmienne środowiska (`env.X`), do psql potokiem. Argumenty widać na liście procesów.
- **Pliki-znaczniki** `.instagram-db-password` i `.credentials-instagram-imported` decydują o tym, że ponowna instalacja nie nadpisze sekretów. Nie kasuj ich.
