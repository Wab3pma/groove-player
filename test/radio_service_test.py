import json
import os
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', 'android', 'app', 'src', 'main', 'python'))
import radio_service


def item(video_id, title='Song'):
    return {'videoId': video_id, 'title': title, 'artists': [{'name': 'Artist'}], 'lengthSeconds': '123'}


class RadioServiceTest(unittest.TestCase):
    def test_interleaves_sources_removes_duplicates_and_seeds(self):
        groups = {'A0000000001': [item('A0000000001'), item('B0000000001'), item('B0000000002')],
                  'A0000000002': [item('B0000000001'), item('C0000000001')]}
        with patch.object(radio_service, '_radio_for_seed', side_effect=lambda seed: groups[seed]):
            response = json.loads(radio_service.run_json(json.dumps({'seeds': list(groups)})))
        self.assertEqual([t['id'] for t in response['tracks']], ['B0000000001', 'C0000000001', 'B0000000002'])
        self.assertEqual(response['tracks'][0]['duration'], 123)

    def test_rejects_invalid_input(self):
        with self.assertRaises(ValueError):
            radio_service.run_json(json.dumps({'seeds': ['bad']}))

    def test_all_seed_failures_surface_error(self):
        with patch.object(radio_service, '_radio_for_seed', side_effect=RuntimeError('network')):
            with self.assertRaisesRegex(RuntimeError, 'network'):
                radio_service.recommendations(['A0000000001'])

    def test_verified_temporary_playlist_is_used(self):
        with patch.object(radio_service, '_playlist_radio', return_value=[item('B0000000001')]) as playlist:
            result = radio_service.recommendations(['A0000000001'], ['A0000000001', 'A0000000002'])
        playlist.assert_called_once_with(['A0000000001', 'A0000000002'])
        self.assertEqual(result['strategy'], 'temporary_playlist')
        self.assertEqual(result['tracks'][0]['id'], 'B0000000001')

    def test_unverified_playlist_falls_back_to_seeds(self):
        with patch.object(radio_service, '_playlist_radio', side_effect=RuntimeError('mismatch')), \
             patch.object(radio_service, '_radio_for_seed', return_value=[item('B0000000001')]):
            result = radio_service.recommendations(['A0000000001'], ['A0000000001', 'A0000000002'])
        self.assertEqual(result['strategy'], 'multi_seed')
        self.assertIsNotNone(result['warning'])

    def test_artist_profile_and_album_normalize_playable_tracks(self):
        artist_id = 'UCwZEU0wAwIyZb4x5G_KJp2w'
        class FakeMusic:
            def __init__(self, **kwargs): pass
            def get_artist(self, value):
                return {'name': 'Artist', 'songs': {'results': [item('A0000000001')]},
                        'albums': {'results': [{'browseId': 'MPREb_test', 'title': 'Album'}]}}
            def get_album(self, value):
                return {'title': 'Album', 'tracks': [item('A0000000001')]}
        with patch.object(radio_service, 'YTMusic', FakeMusic):
            profile = radio_service.artist_profile(artist_id)
            album = radio_service.album_profile('MPREb_test')
        self.assertEqual(profile['songs'][0]['id'], 'A0000000001')
        self.assertEqual(profile['songs'][0]['artistId'], artist_id)
        self.assertEqual(profile['albums'][0]['id'], 'MPREb_test')
        self.assertEqual(album['tracks'][0]['url'], 'https://www.youtube.com/watch?v=A0000000001')

    def test_artist_catalog_uses_browse_ids_and_normalizes_results(self):
        class FakeMusic:
            def __init__(self, **kwargs): pass
            def get_playlist(self, value, limit):
                self.asserted_id = value
                return {'tracks': [item('A0000000001'), {'title': 'unavailable'}]}
            def get_artist_albums(self, value, params, limit):
                return [{'browseId': 'MPREb_test', 'title': 'Album', 'year': 2020}]
        with patch.object(radio_service, 'YTMusic', FakeMusic):
            songs = radio_service.artist_songs('VLOLAK5uy_test')
            albums = radio_service.artist_releases('MPADUCtest', 'params%3D', 'albums')
        self.assertEqual([x['id'] for x in songs['tracks']], ['A0000000001'])
        self.assertEqual(albums['albums'][0]['id'], 'MPREb_test')
        with self.assertRaises(ValueError):
            radio_service.artist_songs('../bad')

    def test_lyrics_are_resolved_from_the_requested_video(self):
        class FakeMusic:
            def __init__(self, **kwargs): pass
            def get_watch_playlist(self, videoId, limit):
                self.video_id = videoId
                return {'lyrics': 'MPLYt_test'} if videoId == 'A0000000001' else {'lyrics': None}
            def get_lyrics(self, browseId, timestamps=False):
                self.asserted_id = browseId
                return {'lyrics': 'Line one\nLine two', 'source': 'Example'}
        with patch.object(radio_service, 'YTMusic', FakeMusic):
            self.assertEqual(radio_service.track_lyrics('A0000000001')['lyrics'], 'Line one\nLine two')
            self.assertIsNone(radio_service.track_lyrics('B0000000001')['lyrics'])
        with self.assertRaises(ValueError):
            radio_service.track_lyrics('invalid')

    def test_timed_lyrics_and_lrc_fallback(self):
        from types import SimpleNamespace
        class FakeMusic:
            def __init__(self, **kwargs): pass
            def get_watch_playlist(self, videoId, limit): return {'lyrics': 'MPLYt_test'}
            def get_lyrics(self, browseId, timestamps=False):
                return {'hasTimestamps': True, 'lyrics': [SimpleNamespace(text='Line', start_time=1250)], 'source': 'YT'}
        with patch.object(radio_service, 'YTMusic', FakeMusic):
            lyrics = radio_service.track_lyrics('A0000000001')
        self.assertEqual(lyrics['lines'][0], {'text': 'Line', 'startMs': 1250})
        self.assertTrue(lyrics['synced'])
        parsed = radio_service._parse_lrc('[00:01.20][00:03.5] Line\n[00:04.123] Next')
        self.assertEqual([x['startMs'] for x in parsed], [1200, 3500, 4123])
        self.assertEqual(radio_service._clean_lyrics_title('Artist - Song (Official Video)', 'Artist'), 'Song')

    def test_home_recommendations_use_likes_and_fall_back_to_charts(self):
        with patch.object(radio_service, 'recommendations', return_value={'tracks': [item('B0000000001')]}):
            self.assertEqual(radio_service.home_recommendations(['A0000000001'])['kind'], 'personal')
        class FakeMusic:
            def __init__(self, **kwargs): pass
            def get_charts(self, country): return {'videos': [{'playlistId': 'PLtest'}]}
            def get_playlist(self, playlistId, limit): return {'tracks': [item('B0000000001'), item('B0000000001')]}
        with patch.object(radio_service, 'YTMusic', FakeMusic):
            result = radio_service.home_recommendations([])
        self.assertEqual(result['kind'], 'charts')
        self.assertEqual([x['id'] for x in result['tracks']], ['B0000000001'])


if __name__ == '__main__':
    unittest.main()
