#!/bin/sh
set -e
cd /app
mkdir -p logs
if [ "$#" -gt 0 ]; then
	exec "$@"
fi
if [ "$ENV" = "production" ]; then
	exec lapis serve production
fi
exec lapis serve
