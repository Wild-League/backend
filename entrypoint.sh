#!/bin/sh
# Django management commands. The public API is the Lapis process.
set -e
cd /app
if [ "$#" -eq 0 ]; then
	echo "Django does not serve HTTP. The public API is Lapis at api:8000." >&2
	echo "python manage.py seed_default_cards" >&2
	echo "python manage.py ensure_nakama_card_fdw" >&2
	exit 1
fi
exec python manage.py "$@"
