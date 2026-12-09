#!/bin/sh
# Ops commands for the Lapis image. Invoke as:
#   docker compose run --rm ops migrate
#   docker compose run --rm ops seed_default_cards [--force] [--base-url URL]
#   docker compose run --rm ops ensure_nakama_card_fdw
set -e
cd /app
mkdir -p logs

usage() {
	echo "Usage: docker compose run --rm ops <command>" >&2
	echo "  migrate" >&2
	echo "  seed_default_cards [--force] [--base-url URL]" >&2
	echo "  ensure_nakama_card_fdw" >&2
	exit 1
}

cmd="${1:-}"
if [ "$#" -gt 0 ]; then
	shift
fi

case "$cmd" in
	migrate)
		for arg in "$@"; do
			if [ "$arg" != "--noinput" ]; then
				echo "unrecognized arguments: $arg" >&2
				exit 2
			fi
		done
		exec lapis migrate --migrations-module db.migrations --transaction individual
		;;
	seed_default_cards)
		exec resty scripts/seed_default_cards.lua "$@"
		;;
	ensure_nakama_card_fdw)
		exec resty scripts/ensure_nakama_card_fdw.lua "$@"
		;;
	*)
		usage
		;;
esac
