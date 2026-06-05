import threading
import uuid

from rest_framework.decorators import action
from rest_framework import viewsets, status
from rest_framework.response import Response
from rest_framework.permissions import IsAuthenticatedOrReadOnly
from django.conf import settings
from django.db.models import Q

from src.api.ap.activities.follow import Follow
from src.api.ap.activities.accept import Accept
from src.api.ap.activities.reject import Reject

from src.api.enums import RelationshipType
from src.api.nakama_friends import (
	nakama_friends_on_accept,
	nakama_friends_on_invite,
	nakama_friends_on_reject,
	nakama_friends_on_remove,
)
from src.api.notify import (
	NOTIFICATION_FRIEND_ACCEPTED,
	NOTIFICATION_FRIEND_REJECTED,
	NOTIFICATION_FRIEND_REMOVED,
	NOTIFICATION_FRIEND_REQUEST,
	notify_relationship_event,
)
from ..serializers import UsersRelationshipSerializer
from ..models import UsersRelationship, Users

ACTIVE_RELATIONSHIP_TYPES = (
	RelationshipType.Friend,
	RelationshipType.FriendRequest,
)


class UsersRelationshipModelViewSet(viewsets.ModelViewSet):
	queryset = UsersRelationship.objects.all()
	serializer_class = UsersRelationshipSerializer
	permission_classes = [IsAuthenticatedOrReadOnly]

	def _enrich_relationship(self, relationship, user_id):
		requester_id = relationship['user_id_requester']
		related_id = relationship['user_id_related']

		requester = Users.objects.get(id=requester_id)
		related = Users.objects.get(id=related_id)

		relationship['requester_username'] = requester.username

		if related_id == user_id:
			relationship['other_username'] = requester.username
		else:
			relationship['other_username'] = related.username

		return relationship

	def create(self, request):
		username = request.data.get('username')
		if not username:
			return Response({ 'error': 'Username is required' }, status=status.HTTP_400_BAD_REQUEST)

		if username == request.user.username:
			return Response({ 'error': 'Cannot add yourself' }, status=status.HTTP_400_BAD_REQUEST)

		try:
			target_user = Users.objects.get(username=username)
		except Users.DoesNotExist:
			return Response({ 'error': 'User not found' }, status=status.HTTP_404_NOT_FOUND)

		requester_id = request.user.id
		related_id = target_user.id

		existing_relationship = UsersRelationship.objects.filter(
			Q(user_id_requester_id=requester_id, user_id_related_id=related_id)
			| Q(user_id_requester_id=related_id, user_id_related_id=requester_id),
			relationship_type__in=ACTIVE_RELATIONSHIP_TYPES,
		).first()

		if existing_relationship:
			return Response(status=status.HTTP_200_OK)

		activity_id = f'{settings.PUBLIC_URL.rstrip("/")}/activities/{uuid.uuid4()}'

		data = {
			'user_id_requester': requester_id,
			'user_id_related': related_id,
			'relationship_type': RelationshipType.FriendRequest,
			'activity_id': activity_id,
		}

		serialized_relationship = UsersRelationshipSerializer(data=data)

		if not serialized_relationship.is_valid():
			return Response(data=serialized_relationship.errors, status=status.HTTP_400_BAD_REQUEST)

		serialized_relationship.save()

		threading.Thread(
			target=Follow(request.user, target_user, activity_id).send,
			daemon=True,
		).start()

		try:
			nakama_friends_on_invite(request.user, target_user)
		except Exception:
			pass

		try:
			notify_relationship_event(
				target_user,
				NOTIFICATION_FRIEND_REQUEST,
				{
					'event': 'friend_request',
					'other_username': request.user.username,
					'relationship_id': serialized_relationship.instance.id,
				},
			)
		except Exception:
			pass

		return Response(status=status.HTTP_201_CREATED)

	def list(self, request):
		user_id = request.user.id
		relationships = UsersRelationship.objects.filter(
			Q(user_id_related_id=user_id) | Q(user_id_requester_id=user_id),
		).exclude(relationship_type=RelationshipType.Rejected)

		serialized_relationships = UsersRelationshipSerializer(relationships, many=True).data

		for relationship in serialized_relationships:
			self._enrich_relationship(relationship, user_id)

		return Response(data=serialized_relationships, status=status.HTTP_200_OK)

	def _parse_friend_request_id(self, request):
		raw_id = request.data.get('friend_request_id')
		if raw_id is None or raw_id == '':
			return None, Response(
				{ 'error': 'friend_request_id is required' },
				status=status.HTTP_400_BAD_REQUEST,
			)

		try:
			return int(raw_id), None
		except (TypeError, ValueError):
			return None, Response(
				{ 'error': 'friend_request_id must be an integer' },
				status=status.HTTP_400_BAD_REQUEST,
			)

	def _get_incoming_friend_request(self, request, friend_request_id):
		try:
			friend_request = UsersRelationship.objects.get(id=friend_request_id)
		except UsersRelationship.DoesNotExist:
			return None, Response(status=status.HTTP_404_NOT_FOUND)

		if friend_request.user_id_related_id != request.user.id:
			return None, Response(status=status.HTTP_403_FORBIDDEN)

		return friend_request, None

	@action(detail=False, methods=['post'])
	def accept_friend_request(self, request):
		friend_request_id, error_response = self._parse_friend_request_id(request)
		if error_response:
			return error_response

		friend_request, error_response = self._get_incoming_friend_request(request, friend_request_id)
		if error_response:
			return error_response

		if friend_request.relationship_type == RelationshipType.Friend:
			return Response(status=status.HTTP_200_OK)

		if friend_request.relationship_type != RelationshipType.FriendRequest:
			return Response(
				{ 'error': 'Not a pending friend request' },
				status=status.HTTP_400_BAD_REQUEST,
			)

		friend_request.relationship_type = RelationshipType.Friend
		friend_request.save()

		requester = Users.objects.get(id=friend_request.user_id_requester_id)
		related = Users.objects.get(id=friend_request.user_id_related_id)

		threading.Thread(
			target=Accept(related, requester, friend_request.id, friend_request.activity_id).send,
			daemon=True,
		).start()

		try:
			nakama_friends_on_accept(related, requester)
		except Exception:
			pass

		try:
			notify_relationship_event(
				requester,
				NOTIFICATION_FRIEND_ACCEPTED,
				{
					'event': 'friend_accepted',
					'other_username': related.username,
					'relationship_id': friend_request.id,
				},
			)
		except Exception:
			pass

		return Response(status=status.HTTP_200_OK)

	@action(detail=False, methods=['post'])
	def reject_friend_request(self, request):
		friend_request_id, error_response = self._parse_friend_request_id(request)
		if error_response:
			return error_response

		friend_request, error_response = self._get_incoming_friend_request(request, friend_request_id)
		if error_response:
			return error_response

		if friend_request.relationship_type == RelationshipType.Rejected:
			return Response(status=status.HTTP_200_OK)

		if friend_request.relationship_type != RelationshipType.FriendRequest:
			return Response(
				{ 'error': 'Not a pending friend request' },
				status=status.HTTP_400_BAD_REQUEST,
			)

		friend_request.relationship_type = RelationshipType.Rejected
		friend_request.save()

		requester = Users.objects.get(id=friend_request.user_id_requester_id)
		related = Users.objects.get(id=friend_request.user_id_related_id)

		threading.Thread(
			target=Reject(related, requester, friend_request.id, friend_request.activity_id).send,
			daemon=True,
		).start()

		try:
			nakama_friends_on_reject(related, requester)
		except Exception:
			pass

		try:
			notify_relationship_event(
				requester,
				NOTIFICATION_FRIEND_REJECTED,
				{
					'event': 'friend_rejected',
					'other_username': related.username,
					'relationship_id': friend_request.id,
				},
			)
		except Exception:
			pass

		return Response(status=status.HTTP_200_OK)

	@action(detail=False, methods=['post'])
	def remove_friend(self, request):
		relationship_id = request.data.get('relationship_id')
		if not relationship_id:
			return Response(
				{ 'error': 'relationship_id is required' },
				status=status.HTTP_400_BAD_REQUEST,
			)

		try:
			relationship = UsersRelationship.objects.get(id=relationship_id)
		except UsersRelationship.DoesNotExist:
			return Response(status=status.HTTP_404_NOT_FOUND)

		user_id = request.user.id
		if relationship.user_id_requester_id != user_id and relationship.user_id_related_id != user_id:
			return Response(status=status.HTTP_403_FORBIDDEN)

		if relationship.relationship_type != RelationshipType.Friend:
			return Response(
				{ 'error': 'Not an active friendship' },
				status=status.HTTP_400_BAD_REQUEST,
			)

		if relationship.user_id_requester_id == user_id:
			other_user = Users.objects.get(id=relationship.user_id_related_id)
		else:
			other_user = Users.objects.get(id=relationship.user_id_requester_id)

		relationship_id = relationship.id
		relationship.delete()

		try:
			nakama_friends_on_remove(request.user, other_user)
		except Exception:
			pass

		try:
			notify_relationship_event(
				other_user,
				NOTIFICATION_FRIEND_REMOVED,
				{
					'event': 'friend_removed',
					'other_username': request.user.username,
					'relationship_id': relationship_id,
				},
			)
		except Exception:
			pass

		return Response(status=status.HTTP_204_NO_CONTENT)
