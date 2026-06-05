import threading

import requests
from django.conf import settings


def post_nakama_rpc(rpc_id: str, payload: dict) -> None:
	nakama_url = getattr(settings, 'NAKAMA_URL', '').rstrip('/')
	http_key = getattr(settings, 'NAKAMA_HTTP_KEY', '')
	if not nakama_url or not http_key:
		return

	try:
		requests.post(
			f'{nakama_url}/v2/rpc/{rpc_id}',
			params={
				'http_key': http_key,
				'unwrap': 'true',
			},
			json=payload,
			timeout=5,
		)
	except Exception:
		pass


def post_nakama_rpc_async(rpc_id: str, payload: dict) -> None:
	threading.Thread(
		target=post_nakama_rpc,
		args=(rpc_id, payload),
		daemon=True,
	).start()
