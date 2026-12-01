-- Hasła z Twoich postów -> przycisk z linkiem (opis: docs/rozmowa.md). Przykład do podmiany na własne.
-- Wgrywanie: docker exec -i n8n-postgres psql -q -v ON_ERROR_STOP=1 -U instagram -d instagram < instagram-hasla.sql
-- Napis na przycisku: maks. 20 znaków. Wyłączenie hasła: aktywne = false (nie kasujemy).
-- DO NOTHING: ponowne uruchomienie instalacji nie nadpisuje zmian ani nie włącza wyłączonych haseł.
-- Zmiana istniejącego hasła: osobny UPDATE.
INSERT INTO hasla (haslo, przycisk, link) VALUES
  (norm('start'), 'Pobierz materiał', 'https://example.com/material')
ON CONFLICT (haslo) DO NOTHING;
