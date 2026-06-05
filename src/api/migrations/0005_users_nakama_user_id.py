from django.db import migrations, models


class Migration(migrations.Migration):

	dependencies = [
		('api', '0004_fix_ap_urls_no_v1'),
	]

	operations = [
		migrations.AddField(
			model_name='users',
			name='nakama_user_id',
			field=models.CharField(blank=True, max_length=64, null=True),
		),
	]
