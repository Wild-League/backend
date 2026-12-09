# AGENTS.md — Wildleague Backend

This file provides guidance for agentic coding agents working in this repository.

---

## Stack Overview

- **Language**: Lua. The public API and the ops commands are Lapis / OpenResty.
- **Public API**: The Compose `api` service listens on port 8000. Edge nginx proxies to `http://api:8000`.
- **Ops commands**: `docker compose run --rm ops migrate`, `seed_default_cards`, and `ensure_nakama_card_fdw`.
- **Database**: PostgreSQL 16. Schema lives in `db/migrations.lua`.
- **Auth**: HS256 JWTs with `SECRET_KEY` and a `user_id` claim.
- **Protocol layer**: ActivityPub, under `src/services/activitypub/`.
- **Game server**: Nakama. Its Lua modules live in `modules/`.
- **File storage**: SeaweedFS.
- **Images**: `api` and `ops` both build from `docker/lapis/Dockerfile`.

---

## Project Structure

- `app.lua`, `config.lua` — Lapis application and environment config
- `db/migrations.lua` — schema
- `scripts/ops.sh` — ops entrypoint on the Lapis image
- `scripts/seed_default_cards.lua`, `scripts/ensure_nakama_card_fdw.lua`
- `src/api/` — Lapis route modules
- `src/services/`, `src/serializers/`
- `spec/` — Lua checks, run with OpenResty
- `modules/` — Nakama Lua. This is not the HTTP app.
- `docker/lapis/` — OpenResty image

---

## Build and run

```bash
docker compose up --build

docker compose run --rm ops migrate
docker compose run --rm ops seed_default_cards
docker compose run --rm ops ensure_nakama_card_fdw
```

`ENV=production` starts Lapis with code caching on (`docker/lapis/entrypoint.sh`).

---

## Testing

Checks live in `spec/*.lua` and run under OpenResty:

```bash
resty spec/auth_spec.lua
```

---

## Formatting

`.editorconfig` uses tabs (width 2), LF, and UTF-8. Use tabs in Lua.

---

## Environment

See `.env.example`.

- `ENV` — `production` enables Lapis code caching.
- `SECRET_KEY` — JWT signing secret.
- `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB` — PostgreSQL.
- `NAKAMA_URL`, `NAKAMA_HTTP_KEY` — Nakama HTTP.
- `API_URL`, `URL`, `PUBLIC_URL`, `DOMAIN` — public origins.
- `SEAWEED_*` — SeaweedFS. `SEAWEED_S3_ENDPOINT` overrides the seed script's default host.
- `DJANGO_SETTINGS_MODULE` — string read by `scripts/seed_default_cards.lua`. It does not load a module. `src.config.prod_settings`, or an empty value together with `ENV=production`, selects the default host `seaweedfs-s3:8333`. Any other value keeps `localhost:8333`.

Do not commit `.env`, `.env.prod`, or credentials.
