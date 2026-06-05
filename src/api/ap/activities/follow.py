from ..types import ActivityType
from ..signed_delivery import post_signed_inbox


class Follow():
	def __init__(self, actor, target_actor, id):
		self.type = ActivityType.Follow
		self.actor = actor
		self.target_actor = target_actor
		self.id = id

	def send(self):
		post_signed_inbox(self.actor, self.target_actor.inbox_url, self.to_dict())

	def to_dict(self):
		return {
			'@context': 'https://www.w3.org/ns/activitystreams',
			'id': self.id,
			'type': self.type,
			'actor': self.actor.long_url,
			'object': self.target_actor.long_url,
		}
