# Copy to prod_settings.py (gitignored) and set ENV=production.
# Inherits dev_settings; override production values below.

from src.config.dev_settings import *  # noqa: F401, F403

DEBUG = False

ALLOWED_HOSTS = ['wildleague.org', 'www.wildleague.org']  # noqa: F405

API_URL = getenv('API_URL', 'https://wildleague.org').rstrip('/')  # noqa: F405
PUBLIC_URL = getenv('PUBLIC_URL', 'https://wildleague.org').rstrip('/')  # noqa: F405

# Trust the X-Forwarded-Proto header set by nginx
SECURE_PROXY_SSL_HEADER = ('HTTP_X_FORWARDED_PROTO', 'https')
SECURE_SSL_REDIRECT = False  # nginx handles the redirect; Django must not loop

CSRF_TRUSTED_ORIGINS = ['https://wildleague.org', 'https://www.wildleague.org']
CSRF_COOKIE_SECURE = True
SESSION_COOKIE_SECURE = True

CORS_ALLOWED_ORIGINS = []  # set to your frontend origin if needed
