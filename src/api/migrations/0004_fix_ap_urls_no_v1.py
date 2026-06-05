from django.conf import settings
from django.db import migrations


def update_urls(apps, schema_editor):
	Users = apps.get_model('api', 'Users')
	base = settings.API_URL.rstrip('/')

	for user in Users.objects.all():
		u = user.username
		user.url = f'{base}/users/{u}'
		user.long_url = f'{base}/users/{u}/json'
		user.inbox_url = f'{base}/users/{u}/inbox/'
		user.outbox_url = f'{base}/users/{u}/outbox/'
		user.save(update_fields=['url', 'long_url', 'inbox_url', 'outbox_url'])


class Migration(migrations.Migration):

	dependencies = [
		('api', '0003_fix_user_ap_urls'),
	]

	operations = [
		migrations.RunPython(update_urls, migrations.RunPython.noop),
	]
