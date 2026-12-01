-- Baza "instagram" (właściciel: instagram) — automat Instagram: komentarz -> wiadomość -> hasło -> link.
-- Idempotentne: można uruchamiać wielokrotnie. Plan: docs/PLAN.md,
-- rozmowa: docs/rozmowa.md. Sekret aplikacji (podpis) i tokeny Meta dla workflowów są
-- w poświadczeniach n8n (zaszyfrowane); kopia tokenu użytkownika systemowego jest tu dla narzędzi (ig-proba.py).

CREATE TABLE IF NOT EXISTS ustawienia (
  id             integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  verify_token   text    NOT NULL,                    -- wpisywany w Meta przy konfiguracji powiadomień
  -- graph.facebook.com: token użytkownika systemowego (bez terminu) z ustawień firmy, konto przez stronę FB.
  api_url        text    NOT NULL DEFAULT 'https://graph.facebook.com/v27.0',
  ig_user_id     text,
  ig_username    text,
  access_token   text,
  token_zapisano timestamptz,
  token_wygasa   timestamptz,                         -- NULL = bez terminu
  ntfy_topic     text
);
ALTER TABLE ustawienia ADD COLUMN IF NOT EXISTS page_id text;

-- Surowe powiadomienia od Meta (jedno wywołanie = jeden wiersz). Tylko z poprawnym podpisem.
CREATE TABLE IF NOT EXISTS zdarzenia (
  id           bigserial PRIMARY KEY,
  odebrano     timestamptz NOT NULL DEFAULT now(),
  obiekt       text NOT NULL CHECK (obiekt ~ '^[a-z_]{1,40}$'),
  pole         text NOT NULL CHECK (pole ~ '^[a-z_:]{1,60}$'),
  podpis       text NOT NULL CHECK (podpis IN ('a', 'b')),  -- a = sekret A (nieużywany), b = klucz tajny aplikacji Meta
  tresc        jsonb NOT NULL,
  przetworzono timestamptz
);
CREATE INDEX IF NOT EXISTS zdarzenia_odebrano_idx ON zdarzenia (odebrano);
CREATE INDEX IF NOT EXISTS zdarzenia_nowe_idx ON zdarzenia (id) WHERE przetworzono IS NULL;

-- Ujednolicenie tekstu do porównań: małe litery, bez polskich znaków, tylko litery i cyfry rozdzielone spacją.
CREATE OR REPLACE FUNCTION norm(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT btrim(regexp_replace(
    -- Wielkie polskie litery jawnie: lower() przy kolacji "C" zmienia tylko litery ASCII.
    lower(translate(coalesce(t, ''), 'ĄĆĘŁŃÓŚŹŻąćęłńóśźżäöüéèáàíúýčřšžť', 'ACELNOSZZacelnoszzaoueeaaiuycrszt')),
    '[^a-z0-9]+', ' ', 'g'))
$$;

-- Hasła z postów -> jeden przycisk z linkiem. Hasło zapisujemy już ujednolicone (norm).
CREATE TABLE IF NOT EXISTS hasla (
  haslo     text PRIMARY KEY CHECK (haslo <> '' AND haslo = norm(haslo)),
  przycisk  text NOT NULL CHECK (char_length(przycisk) BETWEEN 1 AND 20),
  link      text NOT NULL CHECK (link ~ '^https://[^ ]+$'),
  aktywne   boolean NOT NULL DEFAULT true,
  utworzono timestamptz NOT NULL DEFAULT now()
);

-- Teksty wiadomości (klucze stałe; zmiana treści = UPDATE, bez wdrażania workflowów).
CREATE TABLE IF NOT EXISTS teksty (
  klucz text PRIMARY KEY CHECK (klucz IN ('odp_1', 'odp_2', 'odp_3', 'powitanie', 'material', 'dalej', 'nieznane', 'obserwuj')),
  tresc text NOT NULL CHECK (char_length(tresc) BETWEEN 1 AND 640)
);
INSERT INTO teksty (klucz, tresc) VALUES
  ('odp_1', 'Wysłałem Ci wiadomość 📩'),
  ('odp_2', 'Sprawdź wiadomości, już leci 🙌'),
  ('odp_3', 'Gotowe, zajrzyj do DM ✉️'),
  ('powitanie', 'Cześć! 👋 Dzięki za komentarz. Zaobserwuj profil i napisz mi tutaj hasło z opisu posta.'),
  ('material', 'Proszę, tu Twój materiał 👇'),
  ('dalej', 'A jeśli chcesz pójść dalej:'),
  ('nieznane', 'Hmm, nie znam tego hasła 🤔 Sprawdź pisownię w opisie posta i napisz je jeszcze raz.'),
  ('obserwuj', 'Zaobserwuj mój profil, a potem napisz hasło jeszcze raz 🙂')
ON CONFLICT (klucz) DO NOTHING;

-- Trzy stałe przyciski pod każdym materiałem i przy nieznanym haśle.
CREATE TABLE IF NOT EXISTS przyciski_stale (
  kolejnosc integer PRIMARY KEY CHECK (kolejnosc BETWEEN 1 AND 3),
  napis     text NOT NULL CHECK (char_length(napis) BETWEEN 1 AND 20),
  link      text NOT NULL CHECK (link ~ '^https://[^ ]+$')
);
INSERT INTO przyciski_stale (kolejnosc, napis, link) VALUES
  (1, 'Konsultacja', 'https://example.com/konsultacja'),
  (2, 'Newsletter', 'https://example.com/newsletter'),
  (3, 'Kanał YouTube', 'https://example.com/youtube')
ON CONFLICT (kolejnosc) DO NOTHING;

-- Jedna wiadomość na osobę przy danym poście.
CREATE TABLE IF NOT EXISTS komentarze (
  media_id   text NOT NULL,
  igsid      text NOT NULL,
  comment_id text NOT NULL,
  username   text,
  odebrano   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (media_id, igsid)
);

-- Stan rozmowy z osobą: 'czeka' = dostała wiadomość po komentarzu i ma wpisać hasło (ważne 7 dni).
CREATE TABLE IF NOT EXISTS kontakty (
  igsid          text PRIMARY KEY,
  username       text,
  stan           text NOT NULL CHECK (stan IN ('czeka', 'obsluzony')),
  czeka_od       timestamptz,
  nieznane       integer NOT NULL DEFAULT 0,
  zaktualizowano timestamptz NOT NULL DEFAULT now()
);

-- Dziennik wysyłek (bez treści wiadomości odbiorców).
CREATE TABLE IF NOT EXISTS wysylki (
  id     bigserial PRIMARY KEY,
  czas   timestamptz NOT NULL DEFAULT now(),
  igsid  text,
  rodzaj text NOT NULL,
  haslo  text,
  ok     boolean NOT NULL,
  blad   text
);
CREATE INDEX IF NOT EXISTS wysylki_czas_idx ON wysylki (czas);

-- Nowy komentarz: true = pierwszy tej osoby pod tym postem (wysyłamy), false = powtórka (pomijamy).
CREATE OR REPLACE FUNCTION nowy_komentarz(p_media text, p_igsid text, p_comment text, p_username text)
RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO komentarze (media_id, igsid, comment_id, username) VALUES (p_media, p_igsid, p_comment, p_username)
  ON CONFLICT (media_id, igsid) DO NOTHING;
  IF NOT FOUND THEN RETURN false; END IF;
  INSERT INTO kontakty (igsid, username, stan, czeka_od, nieznane) VALUES (p_igsid, p_username, 'czeka', now(), 0)
  ON CONFLICT (igsid) DO UPDATE SET stan = 'czeka', czeka_od = now(), nieznane = 0,
                                    username = coalesce(EXCLUDED.username, kontakty.username), zaktualizowano = now();
  RETURN true;
END $$;

-- Meta ponawia powiadomienia (do 36 h): ta sama wiadomość (mid) liczy się tylko raz.
CREATE TABLE IF NOT EXISTS wiadomosci_odebrane (
  mid  text PRIMARY KEY,
  czas timestamptz NOT NULL DEFAULT now()
);

-- Ten sam materiał tej samej osobie najwyżej raz na 10 minut (dwie wiadomości z hasłem naraz = jedna wysyłka).
-- Rezerwację zwalnia `zwolnij()`, gdy materiał nie poszedł (nieobserwujący, błąd Meta).
CREATE TABLE IF NOT EXISTS material_wyslany (
  igsid text NOT NULL,
  haslo text NOT NULL,
  czas  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (igsid, haslo)
);

-- Co zrobić z wiadomością: 'material' (z hasłem), 'nieznane' (maks. 2 razy) albo 'nic'.
-- Osoba czekająca (≤ 7 dni): hasło może być częścią krótkiej wiadomości (≤ 6 słów). Pozostali: wiadomość = samo hasło.
-- „Nie znam hasła” tylko na krótkie wiadomości (≤ 3 słowa, ≤ 30 znaków): dłuższe to zwykła rozmowa, zostawiamy ją właścicielowi.
DROP FUNCTION IF EXISTS decyzja(text, text);
CREATE OR REPLACE FUNCTION decyzja(p_igsid text, p_tekst text, p_mid text)
RETURNS TABLE (akcja text, haslo text, przycisk text, link text) LANGUAGE plpgsql AS $$
DECLARE
  n text := norm(p_tekst);
  slow integer;
  czeka boolean;
  h hasla%ROWTYPE;
BEGIN
  IF coalesce(p_mid, '') <> '' THEN
    INSERT INTO wiadomosci_odebrane (mid) VALUES (p_mid) ON CONFLICT (mid) DO NOTHING;
    IF NOT FOUND THEN RETURN QUERY SELECT 'nic'::text, NULL::text, NULL::text, NULL::text; RETURN; END IF;
  END IF;
  IF n = '' THEN RETURN QUERY SELECT 'nic'::text, NULL::text, NULL::text, NULL::text; RETURN; END IF;
  slow := array_length(string_to_array(n, ' '), 1);
  SELECT EXISTS (SELECT 1 FROM kontakty k WHERE k.igsid = p_igsid AND k.stan = 'czeka'
                 AND k.czeka_od > now() - interval '7 days') INTO czeka;
  IF czeka AND slow <= 6 THEN
    SELECT * INTO h FROM hasla x WHERE x.aktywne AND (' ' || n || ' ') LIKE ('% ' || x.haslo || ' %')
    ORDER BY char_length(x.haslo) DESC LIMIT 1;
  ELSE
    SELECT * INTO h FROM hasla x WHERE x.aktywne AND x.haslo = n;
  END IF;
  IF h.haslo IS NOT NULL THEN
    INSERT INTO material_wyslany AS mw (igsid, haslo) VALUES (p_igsid, h.haslo)
    -- ON CONSTRAINT zamiast (igsid, haslo): kolumna wyniku „haslo” myliłaby się z kolumną tabeli.
    ON CONFLICT ON CONSTRAINT material_wyslany_pkey DO UPDATE SET czas = now() WHERE mw.czas < now() - interval '10 minutes';
    IF NOT FOUND THEN RETURN QUERY SELECT 'nic'::text, NULL::text, NULL::text, NULL::text; RETURN; END IF;
    RETURN QUERY SELECT 'material'::text, h.haslo, h.przycisk, h.link; RETURN;
  END IF;
  IF czeka AND slow <= 3 AND char_length(n) <= 30 THEN
    UPDATE kontakty k SET nieznane = k.nieznane + 1, zaktualizowano = now()
     WHERE k.igsid = p_igsid AND k.nieznane < 2;
    IF FOUND THEN RETURN QUERY SELECT 'nieznane'::text, NULL::text, NULL::text, NULL::text; RETURN; END IF;
  END IF;
  RETURN QUERY SELECT 'nic'::text, NULL::text, NULL::text, NULL::text;
END $$;

CREATE OR REPLACE FUNCTION obsluzony(p_igsid text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO kontakty (igsid, stan) VALUES (p_igsid, 'obsluzony')
  ON CONFLICT (igsid) DO UPDATE SET stan = 'obsluzony', zaktualizowano = now();
$$;

CREATE OR REPLACE FUNCTION zwolnij(p_igsid text, p_haslo text) RETURNS void LANGUAGE sql AS $$
  DELETE FROM material_wyslany WHERE igsid = p_igsid AND haslo = p_haslo;
$$;

-- Ręczna odpowiedź właściciela (echo o treści innej niż teksty automatu): automat przestaje zaczepiać tę osobę.
CREATE OR REPLACE FUNCTION reczna(p_igsid text, p_tekst text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM teksty t WHERE t.tresc = p_tekst) THEN RETURN false; END IF;
  UPDATE kontakty k SET stan = 'obsluzony', zaktualizowano = now() WHERE k.igsid = p_igsid AND k.stan = 'czeka';
  RETURN FOUND;
END $$;

-- Nieudane wysyłki do alarmu (workflow ig3 co 5 minut): każda zgłaszana raz, bez danych osób.
ALTER TABLE wysylki ADD COLUMN IF NOT EXISTS zgloszono boolean NOT NULL DEFAULT false;
CREATE OR REPLACE FUNCTION do_zgloszenia() RETURNS TABLE (ile bigint, rodzaje text, pierwszy_blad text)
LANGUAGE sql AS $$
  WITH z AS (UPDATE wysylki SET zgloszono = true WHERE NOT ok AND NOT zgloszono RETURNING id, rodzaj, blad)
  SELECT count(*), string_agg(DISTINCT rodzaj, ', '), (SELECT blad FROM z ORDER BY id LIMIT 1) FROM z HAVING count(*) > 0;
$$;

-- Porządki (wołane codziennie przez workflow): dane osób po 12 miesiącach.
CREATE OR REPLACE FUNCTION porzadki() RETURNS text LANGUAGE sql AS $$
  WITH z AS (DELETE FROM zdarzenia WHERE odebrano < now() - interval '12 months' RETURNING 1),
       k AS (DELETE FROM komentarze WHERE odebrano < now() - interval '12 months' RETURNING 1),
       o AS (DELETE FROM kontakty WHERE zaktualizowano < now() - interval '12 months' RETURNING 1),
       w AS (DELETE FROM wysylki WHERE czas < now() - interval '12 months' RETURNING 1),
       m AS (DELETE FROM wiadomosci_odebrane WHERE czas < now() - interval '30 days' RETURNING 1),
       r AS (DELETE FROM material_wyslany WHERE czas < now() - interval '30 days' RETURNING 1)
  SELECT format('zdarzenia %s, komentarze %s, kontakty %s, wysylki %s, mid %s, rezerwacje %s',
                (SELECT count(*) FROM z), (SELECT count(*) FROM k), (SELECT count(*) FROM o), (SELECT count(*) FROM w),
                (SELECT count(*) FROM m), (SELECT count(*) FROM r));
$$;
