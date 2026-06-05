from unittest.mock import patch

from django.test import TestCase
from rest_framework import status
from rest_framework.test import APIClient

from src.api.enums import RelationshipType
from src.api.models import Users, UsersRelationship


class NodeInfoViewTests(TestCase):
	def setUp(self):
		self.client = APIClient()

	def test_well_known_nodeinfo(self):
		response = self.client.get('/.well-known/nodeinfo')
		self.assertEqual(response.status_code, 200)
		body = response.json()
		self.assertEqual(len(body['links']), 1)
		self.assertEqual(
			body['links'][0]['rel'],
			'http://nodeinfo.diaspora.software/ns/schema/2.1',
		)
		self.assertIn('/nodeinfo/2.1', body['links'][0]['href'])

	def test_nodeinfo_2_1(self):
		response = self.client.get('/nodeinfo/2.1')
		self.assertEqual(response.status_code, 200)
		self.assertIn('application/json', response['Content-Type'])
		self.assertIn(
			'http://nodeinfo.diaspora.software/ns/schema/2.1#',
			response['Content-Type'],
		)
		body = response.json()
		self.assertEqual(body['version'], '2.1')
		self.assertEqual(body['software']['name'], 'wildleague')
		self.assertEqual(body['protocols'], ['activitypub'])
		self.assertIn('total', body['usage']['users'])
		self.assertEqual(body['metadata']['name'], 'WildLeague')


class UsersRelationshipViewTests(TestCase):
	@staticmethod
	def _create_test_user(username, email):
		user = Users(
			username=username,
			email=email,
			display_name=f'@{username}',
			domain='@wildleague.org',
			type='Person',
			level=1,
			url=f'http://localhost:3000/{username}',
			long_url=f'http://localhost:3000/{username}/json',
			inbox_url=f'http://localhost:3000/{username}/inbox',
			outbox_url=f'http://localhost:3000/{username}/outbox',
			icon='',
		)
		user.set_password('testpass123')
		user.save()
		return user

	def setUp(self):
		self.client = APIClient()
		self.user_a = self._create_test_user('friendtest_a', 'friendtest_a@example.com')
		self.user_b = self._create_test_user('friendtest_b', 'friendtest_b@example.com')
		self.user_c = self._create_test_user('friendtest_c', 'friendtest_c@example.com')

	def _auth(self, user):
		self.client.force_authenticate(user=user)

	@patch('src.api.views.user_relation.Follow.send')
	def test_invite_and_accept_shows_friend_for_both_users(self, _mock_follow):
		self._auth(self.user_a)
		response = self.client.post('/v1/users/add_friend/', { 'username': 'friendtest_b' }, format='json')
		self.assertEqual(response.status_code, status.HTTP_201_CREATED)

		self._auth(self.user_b)
		list_response = self.client.get('/v1/users/get_friends/')
		self.assertEqual(list_response.status_code, status.HTTP_200_OK)
		body = list_response.json()
		self.assertEqual(len(body), 1)
		self.assertEqual(body[0]['relationship_type'], RelationshipType.FriendRequest)
		self.assertEqual(body[0]['other_username'], 'friendtest_a')
		friend_request_id = body[0]['id']

		with patch('src.api.views.user_relation.Accept.send'):
			accept_response = self.client.post(
				'/v1/users/accept_friend_request/',
				{ 'friend_request_id': friend_request_id },
				format='json',
			)
		self.assertEqual(accept_response.status_code, status.HTTP_200_OK)

		list_b = self.client.get('/v1/users/get_friends/').json()
		self.assertEqual(len(list_b), 1)
		self.assertEqual(list_b[0]['relationship_type'], RelationshipType.Friend)
		self.assertEqual(list_b[0]['other_username'], 'friendtest_a')

		self._auth(self.user_a)
		list_a = self.client.get('/v1/users/get_friends/').json()
		self.assertEqual(len(list_a), 1)
		self.assertEqual(list_a[0]['relationship_type'], RelationshipType.Friend)
		self.assertEqual(list_a[0]['other_username'], 'friendtest_b')

	@patch('src.api.views.user_relation.Follow.send')
	def test_reject_excludes_request_from_list(self, _mock_follow):
		self._auth(self.user_a)
		self.client.post('/v1/users/add_friend/', { 'username': 'friendtest_b' }, format='json')

		self._auth(self.user_b)
		friend_request_id = self.client.get('/v1/users/get_friends/').json()[0]['id']

		with patch('src.api.views.user_relation.Reject.send'):
			self.client.post(
				'/v1/users/reject_friend_request/',
				{ 'friend_request_id': friend_request_id },
				format='json',
			)

		self.assertEqual(self.client.get('/v1/users/get_friends/').json(), [])

	@patch('src.api.views.user_relation.Follow.send')
	@patch('src.api.views.user_relation.Accept.send')
	def test_remove_friend_deletes_row_for_both_users(self, _mock_accept, _mock_follow):
		self._auth(self.user_a)
		self.client.post('/v1/users/add_friend/', { 'username': 'friendtest_b' }, format='json')

		self._auth(self.user_b)
		friend_request_id = self.client.get('/v1/users/get_friends/').json()[0]['id']
		self.client.post(
			'/v1/users/accept_friend_request/',
			{ 'friend_request_id': friend_request_id },
			format='json',
		)

		relationship_id = self.client.get('/v1/users/get_friends/').json()[0]['id']

		self._auth(self.user_a)
		remove_response = self.client.post(
			'/v1/users/remove_friend/',
			{ 'relationship_id': relationship_id },
			format='json',
		)
		self.assertEqual(remove_response.status_code, status.HTTP_204_NO_CONTENT)
		self.assertEqual(self.client.get('/v1/users/get_friends/').json(), [])

		self._auth(self.user_b)
		self.assertEqual(self.client.get('/v1/users/get_friends/').json(), [])

	@patch('src.api.views.user_relation.Follow.send')
	def test_cannot_accept_someone_elses_request(self, _mock_follow):
		self._auth(self.user_a)
		self.client.post('/v1/users/add_friend/', { 'username': 'friendtest_b' }, format='json')

		friend_request_id = UsersRelationship.objects.get(
			user_id_requester_id=self.user_a.id,
			user_id_related_id=self.user_b.id,
		).id

		self._auth(self.user_c)
		with patch('src.api.views.user_relation.Accept.send'):
			response = self.client.post(
				'/v1/users/accept_friend_request/',
				{ 'friend_request_id': friend_request_id },
				format='json',
			)
		self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

	@patch('src.api.views.user_relation.Follow.send')
	@patch('src.api.views.user_relation.Accept.send')
	def test_cannot_remove_friendship_user_is_not_part_of(self, _mock_accept, _mock_follow):
		self._auth(self.user_a)
		self.client.post('/v1/users/add_friend/', { 'username': 'friendtest_b' }, format='json')

		self._auth(self.user_b)
		friend_request_id = self.client.get('/v1/users/get_friends/').json()[0]['id']
		self.client.post(
			'/v1/users/accept_friend_request/',
			{ 'friend_request_id': friend_request_id },
			format='json',
		)
		relationship_id = self.client.get('/v1/users/get_friends/').json()[0]['id']

		self._auth(self.user_c)
		response = self.client.post(
			'/v1/users/remove_friend/',
			{ 'relationship_id': relationship_id },
			format='json',
		)
		self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

	@patch('src.api.views.user_relation.Follow.send')
	def test_cannot_add_self(self, _mock_follow):
		self._auth(self.user_a)
		response = self.client.post('/v1/users/add_friend/', { 'username': 'friendtest_a' }, format='json')
		self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

	def test_inbox_follow_creates_friend_request(self):
		from django.conf import settings

		base = settings.API_URL.rstrip('/')
		self.user_a.long_url = f'{base}/users/friendtest_a/json'
		self.user_a.inbox_url = f'{base}/users/friendtest_a/inbox/'
		self.user_a.save(update_fields=['long_url', 'inbox_url'])
		self.user_b.inbox_url = f'{base}/users/friendtest_b/inbox/'
		self.user_b.save(update_fields=['inbox_url'])

		activity_id = f'{base}/activities/test-follow-1'
		response = self.client.post(
			'/users/friendtest_b/inbox/',
			{
				'@context': 'https://www.w3.org/ns/activitystreams',
				'id': activity_id,
				'type': 'Follow',
				'actor': self.user_a.long_url,
				'object': self.user_b.long_url,
			},
			format='json',
		)
		self.assertEqual(response.status_code, status.HTTP_200_OK)

		relationship = UsersRelationship.objects.get(activity_id=activity_id)
		self.assertEqual(relationship.relationship_type, RelationshipType.FriendRequest)
		self.assertEqual(relationship.user_id_requester_id, self.user_a.id)
		self.assertEqual(relationship.user_id_related_id, self.user_b.id)
