# BudujemyAI IG Bot

Własny automat do Instagrama, działający jak ManyChat, ale **na Twoim serwerze, bez abonamentu**. Ktoś komentuje Twój post, automat odpowiada pod komentarzem i pisze do tej osoby wiadomość. Gdy w wiadomości poda hasło z posta, dostaje właściwy link do materiału oraz Twoje stałe przyciski.

Działa na **n8n** (self-hosted) z bazą **PostgreSQL** i oficjalnym **API Meta** (bez logowania hasłem do Instagrama, bez scrapowania).

Instrukcja wdrożenia krok po kroku z makietą rozmowy i listą kontrolną: **https://igbot.budujemyai.pl** (źródło strony: [`strona/index.html`](strona/index.html)).

## Jak wygląda rozmowa

1. Ktoś pisze **dowolny komentarz** pod **dowolnym postem**.
2. Pod komentarzem pojawia się odpowiedź (losowo jedna z trzech, np. „Wysłałem Ci wiadomość 📩”).
3. Ta osoba dostaje wiadomość prywatną: „Cześć! 👋 Dzięki za komentarz. Zaobserwuj profil i napisz mi tutaj hasło z opisu posta.”
4. Odpisuje hasłem, np. **start**. Wielkość liter, polskie znaki i wykrzyknik nie mają znaczenia.
5. Automat sprawdza, czy ta osoba **obserwuje** Twój profil:
   - **tak** → wiadomość z 1 przyciskiem (link przypisany do hasła) + wiadomość z 3 stałymi przyciskami (np. konsultacja, newsletter, YouTube);
   - **nie** → „Zaobserwuj mój profil, a potem napisz hasło jeszcze raz 🙂”.
6. Nieznane hasło → „Hmm, nie znam tego hasła 🤔…” (najwyżej 2 razy na osobę).

**Automat nie wtrąca się w zwykłe rozmowy:** długich wiadomości nie traktuje jak haseł, milknie, gdy odpiszesz komuś ręcznie, nie odpowiada na „dzięki” po wysłanym materiale, pomija Twoje własne komentarze i ponowione powiadomienia Meta.

## Dlaczego nie gotowiec

Sprawdziliśmy kod dwóch otwartych alternatyw (listopad 2026):

| | Komentarz → DM | Inny link zależnie od odpowiedzi | Gdzie są Twoje klucze |
|---|---|---|---|
| ManyChat | tak | tak | u ManyChata (abonament) |
| OpenReply (MIT) | tak | **nie** (maks. 3 przyciski w jednej wiadomości) | u Ciebie (Next.js + Redis) |
| ZernFlow (MIT) | przez pośrednika | tylko osobny scenariusz na przycisk | u płatnego pośrednika Zernio |
| **Ten bot** | tak | **tak** (hasło → link + sprawdzanie obserwowania) | u Ciebie (n8n + Postgres) |

## Wymagania

- **Serwer z Dockerem** i **n8n ≥ 2.45** (self-hosted) z bazą **PostgreSQL**. Przykładowy zestaw: [`docs/infrastruktura.md`](docs/infrastruktura.md).
- **Publiczny adres HTTPS** dla n8n, który z internetu przepuszcza tylko `/webhook/*` (np. Caddy).
- **Konto Instagram firmowe albo twórcy**, publiczne, **połączone ze stroną na Facebooku**.
- **Portfolio firmowe Meta** (Business Suite). Weryfikacja firmy nie była potrzebna.
- Komputer z **Windows** (skrypt na klucze w PowerShellu) i dostęp SSH do serwera.
- **Claude Code** (albo inny agent AI z dostępem do plików i terminala), który przeprowadzi Cię przez wdrożenie.

## Szybki start

```powershell
git clone <adres tego repozytorium> C:\dev\igbot
cd C:\dev\igbot
claude
```

W Claude Code napisz:

> Przeczytaj CLAUDE.md i przeprowadź mnie przez wdrożenie.

Claude poprowadzi Cię etapami ([`docs/PLAN.md`](docs/PLAN.md)): sprawdzi serwer, zainstaluje automat, przeprowadzi przez klikanie w Meta ([`docs/meta-krok-po-kroku.md`](docs/meta-krok-po-kroku.md)), zrobi próbę i ustawi Twoją rozmowę. Sekrety wpisujesz tylko w oknie skryptu `narzedzia\instagram-sekrety.ps1`, nigdy do czatu.

## Budowa

```
n8n/
  build_instagram.py      generator 3 workflowów n8n (JSON)
  instagram-schema.sql    tabele i funkcje w bazie "instagram" (logika decyzji jest w SQL)
  instagram-hasla.sql     przykładowe hasło (podmień na swoje)
  instagram-setup.sh      instalacja na serwerze: baza, poświadczenia, workflowy (idempotentna)
  instagram-tokeny.sh     tokeny Meta -> zaszyfrowane poświadczenia n8n
  ig-proba.py             ręczne próby API (konto, subskrypcje, zdarzenia, wysyłki)
  proba-lokalna.sh        próba całości na tymczasowej kopii n8n z udawanym API Meta (88 sprawdzeń)
  mock_meta.js            udawane API Meta do próby
narzedzia/
  instagram-sekrety.ps1   okno do wpisania kluczy Meta (Windows), bez wklejania ich do czatu
docs/                     plan, klikanie w Meta, infrastruktura, pułapki, rozmowa
strona/index.html         know-how w jednej stronie (opublikowana: https://igbot.budujemyai.pl)
```

**Workflowy n8n:**

- **ig1 Odbiór**: `GET` potwierdza adres dla Meta (token weryfikacyjny), `POST` sprawdza podpis `X-Hub-Signature-256` (HMAC SHA-256 surowej treści kluczem tajnym aplikacji), zapisuje zdarzenie, odpowiada 200 i uruchamia ig2 w tle. Zły podpis → 401.
- **ig2 Rozmowa**: komentarze → odpowiedź publiczna + wiadomość po komentarzu; wiadomości → funkcja `decyzja()` → materiał / prośba o obserwację / „nie znam hasła” / nic; echa ręcznych odpowiedzi wyłączają automat dla danej osoby. Każda wysyłka trafia do dziennika `wysylki`.
- **ig3 Alarmy i porządki**: co 5 minut zgłasza nieudane wysyłki (bez danych osób) do workflowu błędów; codziennie usuwa dane starsze niż 12 miesięcy.

**Baza `instagram`:** `ustawienia`, `zdarzenia`, `hasla`, `teksty`, `przyciski_stale`, `komentarze` (jedna wiadomość na osobę pod postem), `kontakty` (stan rozmowy), `wysylki` (dziennik), `wiadomosci_odebrane` i `material_wyslany` (ochrona przed dublami). Funkcje: `norm`, `nowy_komentarz`, `decyzja`, `obsluzony`, `zwolnij`, `reczna`, `do_zgloszenia`, `porzadki`.

Tokeny Meta są w zaszyfrowanych poświadczeniach n8n, nie w danych wykonań. Wysyłek nie ponawiamy (ponowienie po przekroczonym czasie dałoby dubel).

## Na co dzień

Wszystko robi się poleceniami SQL na serwerze (Claude zrobi to za Ciebie na prośbę):

```sql
-- nowe hasło (napis na przycisku maks. 20 znaków, link https)
INSERT INTO hasla (haslo, przycisk, link) VALUES (norm('prompty'), 'Pobierz prompty', 'https://example.com/prompty');
-- zmiana tekstu powitania
UPDATE teksty SET tresc = 'Cześć! 👋 …' WHERE klucz = 'powitanie';
-- stałe przyciski
UPDATE przyciski_stale SET napis = 'Konsultacja', link = 'https://example.com/konsultacja' WHERE kolejnosc = 1;
-- wyłączenie hasła
UPDATE hasla SET aktywne = false WHERE haslo = norm('prompty');
```

Zmiany działają od razu, bez restartu. Podgląd: `python3 -I ~/apps/n8n/zrodla/ig-proba.py zdarzenia 10` i tabela `wysylki`. Szczegóły i limity Meta: [`docs/rozmowa.md`](docs/rozmowa.md).

## Licencja

Apache License 2.0, zobacz [`LICENSE`](LICENSE) i [`NOTICE`](NOTICE). Copyright 2026 Daniel Baranowski, BudujemyAI.

n8n jest osobnym produktem na własnej licencji i nie jest częścią tego repozytorium. Korzystanie z API Meta podlega zasadom Meta Platform Terms i Developer Policies.
