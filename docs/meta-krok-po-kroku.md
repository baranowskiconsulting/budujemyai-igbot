# Meta krok po kroku

Ścieżka, która zadziałała 1 grudnia 2026. Meta zmienia napisy w panelu, więc przy każdym ekranie wyślij Claude zrzut, zanim klikniesz „Dalej”, „Utwórz”, „Wygeneruj” albo „Opublikuj”.

> **Rób wszystko w oknie incognito** (Ctrl+Shift+N). Jeśli przeglądarka jest zalogowana na Twój prywatny Instagram, Meta podepnie konto prywatne zamiast firmowego.

## A. Instagram (telefon)

1. Konto firmowe albo twórcy: ☰ → **Typ konta i narzędzia**. Jeśli widzisz „Przełącz na konto profesjonalne”, przełącz się (Firma albo Twórca).
2. Konto publiczne: ☰ → **Prywatność konta** → „Konto prywatne” wyłączone.
3. Dostęp do wiadomości: ☰ → **Ustawienia i aktywność** → **Wiadomości i odpowiedzi do relacji** → **Połączone narzędzia** → **Zezwalaj na dostęp do wiadomości**. Ta opcja jest tylko w aplikacji na telefonie.
4. **Połączenie ze stroną na Facebooku:** **Edytuj profil** → **Strona** → **Połącz istniejącą stronę**. Logujesz się **swoim prywatnym Facebookiem** (stroną zarządza się z prywatnego profilu) i wybierasz stronę firmy. **Bez tego powiadomienia nie będą przychodzić.**

Jeśli na komputerze przełączanie kont na Instagramie prosi o login: konto firmowe ma osobną nazwę i hasło. Ustawisz je na telefonie: Centrum kont → Hasło i zabezpieczenia → Zmień hasło → konto firmowe.

## B. Aplikacja w Meta for Developers

1. **developers.facebook.com** → **Get Started** → zaloguj się **Facebookiem** (nie kontem Meta od gogli) → **My Apps** → **Create App**.
2. **Nazwa:** bez słów *Instagram, Insta, Gram, FB, Face, Book* (Meta odrzuca je także jako fragment nazwy). Np. `MojaFirma Automat`. E-mail kontaktowy: Twój.
3. **Zastosowanie (Use case):** zaznacz **tylko** „Manage messaging & content on Instagram”. Nie zaznaczaj Messengera ani innych.
4. **Firma:** wybierz swoje portfolio firmowe. Status „Unverified business” nie przeszkadza.
5. **Utwórz aplikację.** Przewodnik w okienku możesz zamknąć.
6. **App settings → Basic:** adres polityki prywatności (Privacy Policy URL), kategoria „Firma i strony”, **Zapisz zmiany**. Inspektora ochrony danych nie trzeba wpisywać.

## C. Uprawnienia

1. **Przykłady użycia** → przy Instagramie **Customize**. Zobaczysz komunikat *„API setup with Instagram login is not available for newer apps”*. Tak ma być: nowe aplikacje mają **Unified login**.
2. Po lewej **„API setup with Facebook login”** → kliknij **„Add required messaging permissions”** (dolny przycisk). Doda `pages_read_engagement`, `pages_show_list` i `business_management`. **„Add required content permissions” nie klikaj** (publikowanie postów nie jest potrzebne).
3. **Przykłady użycia** → **Add use cases** → **„Manage everything on your Page”** → w nim **Permissions and features** → `pages_manage_metadata` → **Dodaj**. To uprawnienie jest potrzebne do zapisania strony do aplikacji (etap E).
4. Sprawdź w „Permissions and features”, że `instagram_basic`, `instagram_manage_comments`, `instagram_manage_messages`, `pages_show_list`, `pages_read_engagement`, `business_management` i `pages_manage_metadata` mają status „Ready for testing”.

> Konfiguracja z szablonu („Create from template”) obejmuje tylko konta Instagram, bez strony, a panel w sekcji „Generate access tokens” pokazuje tylko takie konfiguracje. Dlatego tokenu **nie** generujemy w panelu aplikacji, tylko u użytkownika systemowego (D).

## D. Token: użytkownik systemowy

1. **business.facebook.com/settings** (to samo okno incognito) → wybierz swoje portfolio.
2. **Konta → Konta na Instagramie → Dodaj** → zaloguj się na **konto firmowe**. Przełącznik „Zarządzać użytkownikami… dodając profil do listy Osoby?” zostaw **wyłączony**.
3. **Użytkownicy → Użytkownicy systemowi → Dodaj**: nazwa np. `automat-instagram`, rola **Pracownik**.
4. **Przypisz zasoby**, każdy z **pełną kontrolą**: **Aplikacje** → Twoja aplikacja; **Strony** → strona firmy; **Konta na Instagramie** → konto firmowe. Jeśli Instagrama nie ma na liście typów, zamknij okienko, odśwież stronę (F5) i spróbuj jeszcze raz.
5. Najpierw uruchom skrypt (`narzedzia\instagram-sekrety.ps1`), żeby czekał gotowy. Potem **Wygeneruj token**: aplikacja Twoja, ważność **Nigdy**, uprawnienia jak w C.4.
6. Token pokazuje się **tylko raz**: od razu wklej go w skrypcie, opcja **2**. Skrypt sprawdzi go w Meta i pokaże nazwę konta. Możesz też zapisać kopię w menedżerze haseł.

## E. Powiadomienia (webhooks)

1. Skrypt, opcja **1**: przy „Sekret A” sam Enter, przy „Sekret B” **App secret** (App settings → Basic → Wyświetl; 32 znaki: cyfry i litery a–f).
2. **Przykłady użycia** → Customize → **API setup with Unified login** → sekcja **„3. Configure webhooks”**.
3. Skrypt, opcja **3**: do schowka trafi najpierw **Callback URL**, potem **Verify token**. Wklej je i kliknij **Verify and save**.
4. „Attach a client certificate to Webhook requests” (mTLS) zostaw **wyłączone**. Każde powiadomienie i tak sprawdzamy podpisem.
5. Włącz **Subscribe** przy polach: `comments`, `messages`, `messaging_postbacks`.
6. Claude zapisuje do aplikacji **konto** (`ig-proba.py subskrybuj`) **i stronę** (`ig-proba.py subskrybuj-strone`). Bez zapisu strony Meta nie wysyła powiadomień.
7. Przy polu `comments` kliknij **Test**. Claude sprawdzi, czy powiadomienie dotarło z prawidłowym podpisem.

## F. Publikacja i próba

1. Po lewej **Opublikuj** → *„All required app settings are complete”* → **Opublikuj**. Publikację można cofnąć przyciskiem „Unpublish”.
2. Komentarz z prywatnego konta pod dowolnym postem → odpowiedź i wiadomość → hasło → 2 wiadomości z przyciskami.
3. To samo z konta znajomego. W naszym teście wystarczył **Standard Access**: weryfikacja firmy ani przegląd aplikacji nie były potrzebne.
