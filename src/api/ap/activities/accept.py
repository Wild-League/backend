from src.api.ap.types import ActivityType
from ..signed_delivery import post_signed_inbox


class Accept():
	def __init__(self, actor, target_actor, friend_request_id, object_id):
		self.type = ActivityType.Accept
		self.actor = actor
		self.target_actor = target_actor
		self.friend_request_id = friend_request_id
		self.object_id = object_id

	def send(self):
		post_signed_inbox(self.actor, self.target_actor.inbox_url, self.to_dict())

	def to_dict(self):
		return {
			'@context': 'https://www.w3.org/ns/activitystreams',
			'id': f'{self.actor.long_url}#accepts/follows/{self.friend_request_id}',
			'type': 'Accept',
			'actor': self.actor.long_url,
			'object': {
				'id': self.object_id,
				'type': 'Follow',
				'actor': self.actor.long_url,
				'object': self.target_actor.long_url,
			},
		}
