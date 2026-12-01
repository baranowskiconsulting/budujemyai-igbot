# Twoja rozmowa: teksty, przyciski, hasła

Wszystko, co automat pisze, jest w bazie `instagram`. Zmiany działają od razu, bez restartu i bez ponownej instalacji. Polecenia SQL wykonuje Claude na serwerze:

```bash
docker exec -i n8n-postgres psql -U instagram -d instagram <<'SQL'
-- tu polecenia
SQL
```

## Limity Meta

| Element | Limit |
|---|---|
| Napis na przycisku (szybka odpowiedź, przycisk z linkiem) | **20 znaków** |
| Przyciski w jednej wiadomości z przyciskami | **3** |
| Tekst wiadomości z przyciskami | **640 znaków** (baza pilnuje tego limitu) |
| Zwykła wiadomość | 1000 bajtów |
| Link w przycisku | tylko `https://` |

## Teksty (`teksty`)

| Klucz | Kiedy | Domyślnie |
|---|---|---|
| `odp_1`, `odp_2`, `odp_3` | odpowiedź pod komentarzem (losowo jedna) | „Wysłałem Ci wiadomość 📩”, „Sprawdź wiadomości, już leci 🙌”, „Gotowe, zajrzyj do DM ✉️” |
| `powitanie` | pierwsza wiadomość po komentarzu | „Cześć! 👋 Dzięki za komentarz. Zaobserwuj profil i napisz mi tutaj hasło z opisu posta.” |
| `material` | nad przyciskiem z materiałem | „Proszę, tu Twój materiał 👇” |
| `dalej` | nad 3 stałymi przyciskami | „A jeśli chcesz pójść dalej:” |
| `obserwuj` | gdy osoba nie obserwuje | „Zaobserwuj mój profil, a potem napisz hasło jeszcze raz 🙂” |
| `nieznane` | nieznane hasło (maks. 2 razy) | „Hmm, nie znam tego hasła 🤔 Sprawdź pisownię w opisie posta i napisz je jeszcze raz.” |

```sql
UPDATE teksty SET tresc = 'Cześć! 👋 Tu Ania z Pracowni. Zaobserwuj profil i napisz mi tutaj hasło z posta.' WHERE klucz = 'powitanie';
```

Echo wiadomości o treści z tej tabeli automat uznaje za swoje. Inny tekst wysłany z Twojego konta to ręczna odpowiedź, która wyłącza automat dla tej osoby. Dlatego ręcznie nie pisz dokładnie tych samych zdań co automat.

## Stałe przyciski (`przyciski_stale`)

Trzy przyciski pod każdym materiałem i przy nieznanym haśle:

```sql
UPDATE przyciski_stale SET napis = 'Konsultacja',  link = 'https://example.com/konsultacja' WHERE kolejnosc = 1;
UPDATE przyciski_stale SET napis = 'Newsletter',   link = 'https://example.com/newsletter'  WHERE kolejnosc = 2;
UPDATE przyciski_stale SET napis = 'Kanał YouTube', link = 'https://www.youtube.com/@twojkanal' WHERE kolejnosc = 3;
```

## Hasła (`hasla`)

Jedno hasło to jeden przycisk z linkiem. Hasło zapisujemy funkcją `norm()`: małe litery, bez polskich znaków i interpunkcji. Dzięki temu „START!”, „Start” i „start” to to samo hasło.

```sql
-- nowe
INSERT INTO hasla (haslo, przycisk, link) VALUES (norm('prompty'), 'Pobierz prompty', 'https://example.com/prompty');
-- zmiana linku
UPDATE hasla SET link = 'https://example.com/prompty-v2' WHERE haslo = norm('prompty');
-- wyłączenie (nie kasujemy, żeby została historia)
UPDATE hasla SET aktywne = false WHERE haslo = norm('prompty');
-- przykładowe „start” po wdrożeniu możesz wyłączyć
UPDATE hasla SET aktywne = false WHERE haslo = 'start';
```

Wybieraj hasła, które nie są zwykłymi słowami z rozmów (np. „prompty”, „ebook2026”, a nie „tak” czy „dzień”). Osoba, która nie skomentowała posta, dostanie materiał tylko wtedy, gdy napisze **samo hasło**.

## Jak automat rozpoznaje hasło

- Osoba, która w ostatnich 7 dniach dostała wiadomość po komentarzu, może napisać hasło w krótkim zdaniu (do 6 słów), np. „Poproszę: PROMPTY!”.
- Pozostałe osoby: wiadomość musi być samym hasłem.
- Polskie znaki są ujednolicane, więc „ę” = „e”. Odmiana się nie ujednolica: „bazę” to nie „baza”. Dlatego w poście podawaj hasło w formie, którą ktoś przepisze bez zmian.

## Podgląd

```bash
python3 -I ~/apps/n8n/zrodla/ig-proba.py zdarzenia 10
docker exec n8n-postgres psql -U instagram -d instagram -c "select czas, rodzaj, haslo, ok, blad from wysylki order by id desc limit 20"
```
