from django.conf import settings
from django.db import migrations


def update_urls(apps, schema_editor):
	Users = apps.get_model('api', 'Users')
	base = settings.API_URL.rstrip('/')

	for user in Users.objects.all():
		u = user.username
		user.url = f'{base}/v1/users/{u}'
		user.long_url = f'{base}/v1/users/{u}/json'
		user.inbox_url = f'{base}/v1/users/{u}/inbox/'
		user.outbox_url = f'{base}/v1/users/{u}/outbox/'
		user.save(update_fields=['url', 'long_url', 'inbox_url', 'outbox_url'])


class Migration(migrations.Migration):

	dependencies = [
		('api', '0002_card_attack_speed'),
	]

	operations = [
		migrations.RunPython(update_urls, migrations.RunPython.noop),
	]
