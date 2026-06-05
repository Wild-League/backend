import json
from datetime import datetime

from django.db.models import Q
from django.http import JsonResponse
from django.views import View

from src.api.enums import RelationshipType
from src.api.nakama_friends import (
	nakama_friends_on_accept,
	nakama_friends_on_invite,
	nakama_friends_on_reject,
)
from src.api.notify import (
	NOTIFICATION_FRIEND_ACCEPTED,
	NOTIFICATION_FRIEND_REJECTED,
	NOTIFICATION_FRIEND_REQUEST,
	notify_relationship_event,
)
from ..models import Users, UsersRelationship

ACTIVE_RELATIONSHIP_TYPES = (
	RelationshipType.Friend,
	RelationshipType.FriendRequest,
)


class UserInboxView(View):
	# TODO: verify HTTP Signatures when federating with remote instances

	def post(self, request, username):
		try:
			activity = json.loads(request.body)
		except json.JSONDecodeError:
			return JsonResponse({ 'error': 'invalid json' }, status=400)

		if not isinstance(activity, dict):
			return JsonResponse({ 'error': 'invalid activity' }, status=400)

		activity_type = activity.get('type')

		if activity_type == 'Follow':
			return self._handle_follow(activity, username)
		if activity_type == 'Accept':
			return self._handle_accept(activity)
		if activity_type == 'Reject':
			return self._handle_reject(activity)

		return JsonResponse({}, status=200)

	def _get_user_by_actor_url(self, actor_url):
		if not actor_url:
			return None

		return Users.objects.filter(
			Q(long_url=actor_url) | Q(url=actor_url)
		).first()

	def _handle_follow(self, activity, username):
		try:
			target_user = Users.objects.get(username=username)
		except Users.DoesNotExist:
			return JsonResponse({ 'error': 'user not found' }, status=404)

		requester = self._get_user_by_actor_url(activity.get('actor'))
		if not requester:
			return JsonResponse({ 'error': 'actor not found' }, status=400)

		if requester.id == target_user.id:
			return JsonResponse({ 'error': 'cannot follow yourself' }, status=400)

		activity_id = activity.get('id')
		if not activity_id:
			return JsonResponse({ 'error': 'activity id required' }, status=400)

		existing = UsersRelationship.objects.filter(
			Q(user_id_requester_id=requester.id, user_id_related_id=target_user.id)
			| Q(user_id_requester_id=target_user.id, user_id_related_id=requester.id),
			relationship_type__in=ACTIVE_RELATIONSHIP_TYPES,
		).first()

		if existing:
			return JsonResponse({}, status=200)

		relationship = UsersRelationship.objects.create(
			user_id_requester_id=requester.id,
			user_id_related_id=target_user.id,
			relationship_type=RelationshipType.FriendRequest,
			activity_id=activity_id,
			created_at=datetime.now().date(),
		)

		try:
			nakama_friends_on_invite(requester, target_user)
		except Exception:
			pass

		try:
			notify_relationship_event(
				target_user,
				NOTIFICATION_FRIEND_REQUEST,
				{
					'event': 'friend_request',
					'other_username': requester.username,
					'relationship_id': relationship.id,
				},
			)
		except Exception:
			pass

		return JsonResponse({}, status=200)

	def _follow_activity_id(self, activity):
		obj = activity.get('object')
		if isinstance(obj, dict):
			return obj.get('id')
		if isinstance(obj, str):
			return obj
		return None

	def _handle_accept(self, activity):
		follow_id = self._follow_activity_id(activity)
		if not follow_id:
			return JsonResponse({ 'error': 'follow activity id required' }, status=400)

		try:
			relationship = UsersRelationship.objects.get(activity_id=follow_id)
		except UsersRelationship.DoesNotExist:
			return JsonResponse({ 'error': 'relationship not found' }, status=404)

		if relationship.relationship_type == RelationshipType.Friend:
			return JsonResponse({}, status=200)

		if relationship.relationship_type != RelationshipType.FriendRequest:
			return JsonResponse({ 'error': 'not a pending friend request' }, status=400)

		relationship.relationship_type = RelationshipType.Friend
		relationship.save(update_fields=['relationship_type'])

		try:
			requester = Users.objects.get(id=relationship.user_id_requester_id)
			related = Users.objects.get(id=relationship.user_id_related_id)
			nakama_friends_on_accept(related, requester)
			notify_relationship_event(
				requester,
				NOTIFICATION_FRIEND_ACCEPTED,
				{
					'event': 'friend_accepted',
					'other_username': related.username,
					'relationship_id': relationship.id,
				},
			)
		except Exception:
			pass

		return JsonResponse({}, status=200)

	def _handle_reject(self, activity):
		follow_id = self._follow_activity_id(activity)
		if not follow_id:
			return JsonResponse({ 'error': 'follow activity id required' }, status=400)

		try:
			relationship = UsersRelationship.objects.get(activity_id=follow_id)
		except UsersRelationship.DoesNotExist:
			return JsonResponse({ 'error': 'relationship not found' }, status=404)

		if relationship.relationship_type == RelationshipType.Rejected:
			return JsonResponse({}, status=200)

		if relationship.relationship_type != RelationshipType.FriendRequest:
			return JsonResponse({ 'error': 'not a pending friend request' }, status=400)

		relationship.relationship_type = RelationshipType.Rejected
		relationship.save(update_fields=['relationship_type'])

		try:
			requester = Users.objects.get(id=relationship.user_id_requester_id)
			related = Users.objects.get(id=relationship.user_id_related_id)
			nakama_friends_on_reject(related, requester)
			notify_relationship_event(
				requester,
				NOTIFICATION_FRIEND_REJECTED,
				{
					'event': 'friend_rejected',
					'other_username': related.username,
					'relationship_id': relationship.id,
				},
			)
		except Exception:
			pass

		return JsonResponse({}, status=200)
