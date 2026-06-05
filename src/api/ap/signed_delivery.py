import base64
import hashlib
import json
import time
from urllib.parse import urlparse

import requests
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding


def post_signed_inbox(actor, inbox_url, activity):
	activity_digest = base64.b64encode(
		hashlib.sha256(json.dumps(activity).encode()).digest()
	).decode('utf-8')

	parsed = urlparse(inbox_url)
	host = parsed.netloc
	path = parsed.path or '/'

	key_id = f'{actor.long_url}#main-key'
	current_time = time.strftime('%a, %d %b %Y %H:%M:%S GMT', time.gmtime())

	sig_string = (
		f'(request-target): post {path}\n'
		f'host: {host}\n'
		f'date: {current_time}\n'
		f'digest: sha-256={activity_digest}'
	)

	private_key = serialization.load_pem_private_key(
		bytes(actor.private_key, 'utf-8'),
		password=None,
	)
	signature = base64.b64encode(
		private_key.sign(sig_string.encode('utf-8'), padding.PKCS1v15(), hashes.SHA256())
	).decode('utf-8')

	headers = {
		'Host': host,
		'Date': current_time,
		'Digest': f'sha-256={activity_digest}',
		'Signature': (
			f'keyId="{key_id}",algorithm="rsa-sha256",'
			f'headers="(request-target) host date digest",'
			f'signature="{signature}"'
		),
		'Content-Type': 'application/activity+json',
	}

	requests.post(inbox_url, headers=headers, json=activity, timeout=10)
