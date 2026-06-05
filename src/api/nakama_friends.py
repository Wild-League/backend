from .models import Users
from .nakama_client import post_nakama_rpc_async


def _can_sync(actor: Users | None, target: Users | None) -> bool:
	return bool(
		actor
		and target
		and actor.nakama_user_id
		and target.nakama_user_id
		and actor.nakama_user_id != target.nakama_user_id
	)


def nakama_friends_add(actor: Users, target: Users) -> None:
	"""Nakama: actor sends a friend invite to target (see Heroic Labs friends docs)."""
	if not _can_sync(actor, target):
		return

	post_nakama_rpc_async('friends_add', {
		'user_id': actor.nakama_user_id,
		'username': actor.username,
		'friend_user_id': target.nakama_user_id,
	})


def nakama_friends_delete(actor: Users, target: Users) -> None:
	"""Nakama: actor removes target from their friends list."""
	if not _can_sync(actor, target):
		return

	post_nakama_rpc_async('friends_delete', {
		'user_id': actor.nakama_user_id,
		'username': actor.username,
		'friend_user_id': target.nakama_user_id,
	})


def nakama_friends_unlink(user_a: Users, user_b: Users) -> None:
	"""Remove friendship edges in both directions."""
	nakama_friends_delete(user_a, user_b)
	nakama_friends_delete(user_b, user_a)


def nakama_friends_on_invite(requester: Users, target: Users) -> None:
	nakama_friends_add(requester, target)


def nakama_friends_on_accept(accepter: Users, requester: Users) -> None:
	# Mutual friendship: requester invited accepter, then accepter adds requester back (Nakama friends docs).
	nakama_friends_add(requester, accepter)
	nakama_friends_add(accepter, requester)


def nakama_friends_on_reject(rejector: Users, requester: Users) -> None:
	nakama_friends_unlink(rejector, requester)


def nakama_friends_on_remove(user: Users, other: Users) -> None:
	nakama_friends_unlink(user, other)
