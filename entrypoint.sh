#!/bin/sh
# Leftover Django CLI (tests and the old HTTP app). Schema, card seed, and the
# Nakama foreign table run through scripts/ops.sh on the Lapis image.
set -e
cd /app
if [ "$#" -eq 0 ]; then
	echo "Django does not serve HTTP. The public API is Lapis at api:8000." >&2
	echo "docker compose run --rm ops migrate" >&2
	echo "docker compose run --rm ops seed_default_cards" >&2
	echo "docker compose run --rm ops ensure_nakama_card_fdw" >&2
	exit 1
fi
exec python manage.py "$@"
