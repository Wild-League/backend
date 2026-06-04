from rest_framework.decorators import action
from rest_framework import viewsets, status
from rest_framework.response import Response
from rest_framework.permissions import IsAuthenticatedOrReadOnly
from django.conf import settings
from django.db.models import Q
import uuid

from src.api.ap.activities.follow import Follow
from src.api.ap.activities.accept import Accept
from src.api.ap.activities.reject import Reject

from src.api.enums import RelationshipType
from ..serializers import UsersRelationshipSerializer
from ..models import UsersRelationship, Users

class UsersRelationshipModelViewSet(viewsets.ModelViewSet):
	queryset = UsersRelationship.objects.all()
	serializer_class = UsersRelationshipSerializer
	permission_classes = [IsAuthenticatedOrReadOnly]

	def create(self, request):
		data = request.data
		data['user_id_requester'] = request.user.id
		data['relationship_type'] = RelationshipType.FriendRequest

		if data.get('username'):
			try:
				sender_user = request.user
				target_user = Users.objects.get(username=data['username'])
				data['user_id_related'] = target_user.id

				id = uuid.uuid4()
				data['activity_id'] = f'{settings.FRONT_URL}{id}'

				follow = Follow(sender_user, target_user, data['activity_id'])
				follow.send()
			except Users.DoesNotExist:
				return Response({ 'error': 'User not found' }, status=status.HTTP_404_NOT_FOUND)
		else:
			return Response({ 'error': 'Username is required' }, status=status.HTTP_400_BAD_REQUEST)


		existing_relationship = UsersRelationship.objects.filter(
			user_id_requester=data['user_id_requester'],
			user_id_related=data['user_id_related']
		).first()

		if existing_relationship:
			return Response(status=status.HTTP_200_OK)

		serialized_relationship = UsersRelationshipSerializer(data=data)

		if serialized_relationship.is_valid():
			serialized_relationship.save()
			return Response(status=status.HTTP_201_CREATED)

		return Response(data=serialized_relationship.errors, status=status.HTTP_400_BAD_REQUEST)


	# TODO: split into `list_of_friend_requests` and `list_of_friends`
	def list(self, request):
		user_id = request.user.id
		relationships = UsersRelationship.objects.filter(
			Q(user_id_related=user_id) | Q(user_id_requester=user_id)
		)
		serialized_relationships = UsersRelationshipSerializer(relationships, many=True).data

		for relationship in serialized_relationships:
			requester_id = relationship['user_id_requester']
			related_id = relationship['user_id_related']
			other_id = related_id if requester_id == user_id else requester_id

			try:
				requester = Users.objects.get(id=requester_id)
				other_user = Users.objects.get(id=other_id)
			except Users.DoesNotExist:
				continue

			relationship['requester_username'] = requester.username
			relationship['friend_username'] = other_user.username

		return Response(data=serialized_relationships, status=status.HTTP_200_OK)


	@action(detail=False, methods=['post'])
	def accept_friend_request(self, request):
		friend_request_id = request.data.get('friend_request_id')
		if not friend_request_id:
			return Response({'error': 'friend_request_id is required'}, status=status.HTTP_400_BAD_REQUEST)

		try:
			friend_request = UsersRelationship.objects.get(id=friend_request_id)
		except UsersRelationship.DoesNotExist:
			return Response(status=status.HTTP_404_NOT_FOUND)

		if friend_request.user_id_related_id != request.user.id:
			return Response(status=status.HTTP_403_FORBIDDEN)

		friend_request.relationship_type = RelationshipType.Friend
		friend_request.save()

		accept = Accept(friend_request.user_id_requester, friend_request.user_id_related, friend_request.id, friend_request.activity_id)
		accept.send()

		return Response(status=status.HTTP_200_OK)


	@action(detail=False, methods=['post'])
	def reject_friend_request(self, request):
		friend_request_id = request.data.get('friend_request_id')
		if not friend_request_id:
			return Response({'error': 'friend_request_id is required'}, status=status.HTTP_400_BAD_REQUEST)

		try:
			friend_request = UsersRelationship.objects.get(id=friend_request_id)
		except UsersRelationship.DoesNotExist:
			return Response(status=status.HTTP_404_NOT_FOUND)

		if friend_request.user_id_related_id != request.user.id:
			return Response(status=status.HTTP_403_FORBIDDEN)

		friend_request.relationship_type = RelationshipType.Rejected
		friend_request.save()

		reject = Reject(friend_request.user_id_requester, friend_request.user_id_related, friend_request.id, friend_request.activity_id)
		reject.send()

		return Response(status=status.HTTP_200_OK)


	@action(detail=False, methods=['post'])
	def remove_friend(self, request):
		relationship_id = request.data.get('relationship_id') or request.data.get('friend_id')
		if not relationship_id:
			return Response({'error': 'relationship_id is required'}, status=status.HTTP_400_BAD_REQUEST)

		try:
			relationship = UsersRelationship.objects.get(id=relationship_id)
		except UsersRelationship.DoesNotExist:
			return Response(status=status.HTTP_404_NOT_FOUND)

		user_id = request.user.id
		if relationship.user_id_requester_id != user_id and relationship.user_id_related_id != user_id:
			return Response(status=status.HTTP_403_FORBIDDEN)

		if relationship.relationship_type != RelationshipType.Friend:
			return Response({'error': 'Not an accepted friend'}, status=status.HTTP_400_BAD_REQUEST)

		relationship.delete()
		return Response(status=status.HTTP_200_OK)
