from django.conf import settings


def ap_user_urls(username):
	base = settings.API_URL.rstrip('/')
	return {
		'url': f'{base}/users/{username}',
		'long_url': f'{base}/users/{username}/json',
		'inbox_url': f'{base}/users/{username}/inbox/',
		'outbox_url': f'{base}/users/{username}/outbox/',
	}
