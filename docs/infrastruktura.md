# Infrastruktura

Automat to trzy workflowy n8n i baza `instagram` w tym samym Postgresie, którego używa n8n. Jeśli masz już n8n z Postgresem w Dockerze, wystarczy ustawić zmienne w `instagram-setup.sh`. Jeśli nie, poniżej jest zestaw, na którym działa u nas.

## Wymagania

- Linux z Dockerem i `docker compose`, `jq`, `openssl`, `curl`, `python3` (instalacja i narzędzia działają na hoście).
- **n8n ≥ 2.45** z bazą **PostgreSQL** (testowane: `n8nio/n8n:2.45.7`, `postgres:17.11-alpine`).
- Publiczny adres HTTPS (np. `n8n.example.com`), który z internetu przepuszcza **tylko `/webhook/*`**. Edytor n8n trzymaj za VPN-em albo na localhost.

## docker compose (przykład)

```yaml
# ~/apps/n8n/compose.yml — sekrety w .env (chmod 600): POSTGRES_PASSWORD, N8N_ENCRYPTION_KEY
name: n8n
services:
  postgres:
    image: postgres:17.11-alpine
    container_name: n8n-postgres
    restart: unless-stopped
    environment:
      POSTGRES_DB: n8n
      POSTGRES_USER: n8n
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
    volumes: [pg-data:/var/lib/postgresql/data]
    networks: [n8n]
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U n8n -d n8n"]
      interval: 10s
      retries: 10
  n8n:
    image: n8nio/n8n:2.45.7
    container_name: n8n
    restart: unless-stopped
    depends_on:
      postgres: { condition: service_healthy }
    ports: ["127.0.0.1:5678:5678"]      # edytor tylko lokalnie albo przez VPN
    environment:
      DB_TYPE: postgresdb
      DB_POSTGRESDB_HOST: postgres
      DB_POSTGRESDB_DATABASE: n8n
      DB_POSTGRESDB_USER: n8n
      DB_POSTGRESDB_PASSWORD: ${POSTGRES_PASSWORD}
      N8N_ENCRYPTION_KEY: ${N8N_ENCRYPTION_KEY}   # kopia w menedżerze haseł!
      N8N_WEBHOOK_URL: https://n8n.example.com/
      N8N_PROXY_HOPS: "1"
      GENERIC_TIMEZONE: Europe/Warsaw
      N8N_DIAGNOSTICS_ENABLED: "false"
      N8N_RUNNERS_ENABLED: "true"
      N8N_BLOCK_ENV_ACCESS_IN_NODE: "true"
      EXECUTIONS_DATA_PRUNE: "true"
      EXECUTIONS_DATA_MAX_AGE: "720"          # dane wykonań (także treści wiadomości) 30 dni
    volumes: [n8n-data:/home/node/.n8n]
    networks: [n8n, proxy]
networks:
  n8n: {}
  proxy: { external: true }
volumes:
  pg-data: {}
  n8n-data: {}
```

Z takim zestawem domyślne zmienne `instagram-setup.sh` pasują bez zmian: `N8N_C=n8n`, `PG_C=n8n-postgres`, `PG_HOST=postgres`, `PG_SUPER=n8n`, `N8N_DB=n8n`, `KATALOG=~/apps/n8n`. Ustaw tylko `N8N_PUBLIC_URL=https://n8n.example.com`.

## Caddy: tylko `/webhook/*` z internetu

```
n8n.example.com {
	handle /webhook/* {
		reverse_proxy n8n:5678
	}
	handle {
		respond 404
	}
}
```

Caddy sam pobiera i odnawia certyfikat. Sprawdź z zewnątrz: `/`, `/rest/…` i `/webhook-test/…` mają dawać 404, a `/webhook/x` ma dochodzić do n8n.

## Co warto wiedzieć o n8n (dotyczy generatora)

- **Węzeł Postgres w wersji 2.8.** Każde `{{ }}` w parametrach zapytania to jedna wartość. Starsze wersje (np. 2.6) brały tylko wyrażenia, dzieliły wynik po przecinkach i gubiły puste wartości (błąd „there is no parameter $5”).
- **Code node bez modułu `crypto`** (task runners, `N8N_BLOCK_ENV_ACCESS_IN_NODE`). Podpis HMAC liczy węzeł **Crypto** z poświadczeniem typu „Crypto”, z surowej treści (`rawBody` w węźle Webhook). Porównanie w stałym czasie robi Code node.
- **Import i publikacja z wiersza poleceń** (`n8n import:workflow`, `n8n publish:workflow`) działają, gdy n8n chodzi, ale zmiany wchodzą dopiero po restarcie. `publish:workflow` w działającym kontenerze potrzebuje innego portu brokera: `-e N8N_RUNNERS_BROKER_PORT=5699`.
- **Po restarcie** `/healthz` odpowiada 200, zanim webhooki są zarejestrowane. Odczekaj ok. 15 s przed sprawdzeniem.
- **Poświadczenia importowane z tym samym `id` nadpisują poprzednie bez restartu.** Tak skrypt z kluczami podmienia sekret i tokeny.

## Kopie zapasowe

Dopisz bazę `instagram` do nocnego `pg_dump`, np.:

```bash
docker exec n8n-postgres pg_dump -U n8n -d instagram --no-owner | gzip > ~/apps/n8n/dumps/instagram-$(date +%F).sql.gz
```

Klucz `N8N_ENCRYPTION_KEY` trzymaj też w menedżerze haseł: bez niego zaszyfrowanych poświadczeń z kopii nie da się odczytać.
