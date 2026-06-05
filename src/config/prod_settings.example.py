# Copy to prod_settings.py (gitignored) and set ENV=production.
# Inherits dev_settings; override production values below.

from src.config.dev_settings import *  # noqa: F401, F403

DEBUG = False
API_URL = getenv('API_URL', 'https://api.example.com').rstrip('/')  # noqa: F405
