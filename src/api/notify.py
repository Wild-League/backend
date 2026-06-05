from .nakama_client import post_nakama_rpc_async

NOTIFICATION_FRIEND_REQUEST = -1
NOTIFICATION_FRIEND_ACCEPTED = -2
NOTIFICATION_FRIEND_REJECTED = -3
NOTIFICATION_FRIEND_REMOVED = -4


def notify_relationship_event(target_user, code: int, content: dict) -> None:
	if not target_user or not target_user.nakama_user_id:
		return

	post_nakama_rpc_async('send_notification', {
		'user_id': target_user.nakama_user_id,
		'subject': content.get('event', 'social'),
		'content': content,
		'code': code,
	})
