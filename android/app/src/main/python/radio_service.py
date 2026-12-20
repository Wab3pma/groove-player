"""Stateless, unauthenticated YouTube Music radio adapter."""
import concurrent.futures
import difflib
import json
import re
from urllib.parse import parse_qs, urlparse
import requests
from ytmusicapi import YTMusic

VIDEO_ID = re.compile(r'^[A-Za-z0-9_-]{11}$')


class TimedSession(requests.Session):
    def request(self, *args, **kwargs):
        kwargs.setdefault('timeout', (10, 20))
        return super().request(*args, **kwargs)


def _radio_for_seed(seed):
    with TimedSession() as session:
        api = YTMusic(requests_session=session)
        result = api.get_watch_playlist(videoId=seed, radio=True, limit=25)
        return result.get('tracks') or []


def _playlist_radio(video_ids):
    """Create a temporary YouTube watch list and verify it in YouTube Music."""
    with TimedSession() as session:
        response = session.get('https://www.youtube.com/watch_videos',
                               params={'video_ids': ','.join(video_ids)},
                               allow_redirects=False)
        if response.status_code not in (302, 303, 307, 308):
            raise RuntimeError('YouTube не создал временный список')
        location = urlparse(response.headers.get('Location', ''))
        if location.scheme != 'https' or location.hostname not in ('youtube.com', 'www.youtube.com'):
            raise RuntimeError('Некорректное перенаправление YouTube')
        temporary_id = parse_qs(location.query).get('list', [''])[0]
        if not re.fullmatch(r'TL[A-Za-z0-9_-]+', temporary_id):
            raise RuntimeError('Не найден ID временного списка')
        api = YTMusic(requests_session=session)
        actual = api.get_watch_playlist(playlistId=temporary_id, limit=len(video_ids)).get('tracks') or []
        actual_ids = [x.get('videoId') for x in actual]
        if actual_ids != video_ids:
            raise RuntimeError('YouTube Music вернул другой состав или порядок списка')
        result = api.get_watch_playlist(playlistId='RDAMPL' + temporary_id, radio=True, limit=25)
        candidates = result.get('tracks') or []
        if not candidates:
            raise RuntimeError('YouTube Music не вернул радио по временному списку')
        return candidates


def _normalise(item):
    if item.get('isAvailable') is False:
        return None
    video_id = item.get('videoId')
    if not isinstance(video_id, str) or not VIDEO_ID.fullmatch(video_id):
        return None
    name = item.get('title')
    if not isinstance(name, str) or not name.strip():
        return None
    artists = item.get('artists') or []
    artist = ', '.join(a['name'] for a in artists if isinstance(a, dict) and a.get('name'))
    thumbnails = item.get('thumbnails') or item.get('thumbnail') or []
    thumbnail = next((t.get('url') for t in reversed(thumbnails) if isinstance(t, dict) and t.get('url')), '')
    track = {'id': video_id, 'title': name, 'artist': artist or 'Неизвестный исполнитель',
             'url': 'https://www.youtube.com/watch?v=' + video_id,
             'channelUrl': '', 'thumbnail': thumbnail}
    artist_id = next((a.get('id') for a in artists if isinstance(a, dict) and isinstance(a.get('id'), str) and a['id'].startswith('UC')), None)
    if artist_id:
        track['artistId'] = artist_id
        track['channelUrl'] = 'https://music.youtube.com/channel/' + artist_id
    duration = item.get('lengthSeconds')
    if isinstance(duration, str) and duration.isdigit():
        duration = int(duration)
    if not duration:
        duration = item.get('duration_seconds')
    if isinstance(duration, int) and duration > 0:
        track['duration'] = duration
    return track


def _thumbnail(item):
    values = item.get('thumbnails') or item.get('thumbnail') or []
    return next((x.get('url') for x in reversed(values) if isinstance(x, dict) and x.get('url')), '')


def find_artists(name):
    with TimedSession() as session:
        results = YTMusic(requests_session=session).search(name, filter='artists', limit=12)
    return [{'name': x['artist'], 'id': x['browseId'], 'thumbnail': _thumbnail(x)}
            for x in results if isinstance(x.get('artist'), str) and isinstance(x.get('browseId'), str)]


def artist_profile(artist_id):
    if not re.fullmatch(r'UC[A-Za-z0-9_-]{22}', artist_id):
        raise ValueError('Некорректный ID исполнителя')
    with TimedSession() as session:
        data = YTMusic(requests_session=session).get_artist(artist_id)
    songs = [_normalise(x) for x in (data.get('songs') or {}).get('results', []) if isinstance(x, dict)]
    for song in songs:
        if song:
            if song['artist'] == 'Неизвестный исполнитель':
                song['artist'] = data.get('name') or song['artist']
            if not song.get('artistId'):
                song['artistId'] = artist_id
                song['channelUrl'] = 'https://music.youtube.com/channel/' + artist_id
    albums = []
    for group, label in (('albums', 'Альбом'), ('singles', 'Сингл')):
        for album in (data.get(group) or {}).get('results', []):
            if isinstance(album, dict) and album.get('browseId') and album.get('title'):
                albums.append({'id': album['browseId'], 'title': album['title'], 'year': str(album.get('year') or ''),
                               'type': label, 'thumbnail': _thumbnail(album)})
    return {'id': artist_id, 'channelId': data.get('channelId') or '', 'name': data.get('name') or '', 'description': data.get('description') or '',
            'thumbnail': _thumbnail(data), 'subscribers': data.get('subscribers') or '',
            'songs': [x for x in songs if x], 'albums': albums,
            'songsBrowseId': (data.get('songs') or {}).get('browseId') or '',
            'albumsBrowseId': (data.get('albums') or {}).get('browseId') or '',
            'albumsParams': (data.get('albums') or {}).get('params') or '',
            'singlesBrowseId': (data.get('singles') or {}).get('browseId') or '',
            'singlesParams': (data.get('singles') or {}).get('params') or ''}


def artist_songs(browse_id):
    if not isinstance(browse_id, str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,200}', browse_id):
        raise ValueError('Некорректный список треков')
    with TimedSession() as session:
        data = YTMusic(requests_session=session).get_playlist(browse_id, limit=100)
    tracks = [_normalise(x) for x in data.get('tracks', []) if isinstance(x, dict)]
    return {'tracks': [t for t in tracks if t]}


def artist_releases(browse_id, params, kind):
    if not isinstance(browse_id, str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,200}', browse_id) or not isinstance(params, str) or len(params) > 500:
        raise ValueError('Некорректный список релизов')
    with TimedSession() as session:
        results = YTMusic(requests_session=session).get_artist_albums(browse_id, params, limit=100)
    label = 'Сингл' if kind == 'singles' else 'Альбом'
    return {'albums': [{'id': x['browseId'], 'title': x['title'], 'year': str(x.get('year') or ''), 'type': label, 'thumbnail': _thumbnail(x)}
                       for x in results if isinstance(x, dict) and x.get('browseId') and x.get('title')]}


def album_profile(album_id):
    if not re.fullmatch(r'MPREb_[A-Za-z0-9_-]+', album_id):
        raise ValueError('Некорректный ID релиза')
    with TimedSession() as session:
        data = YTMusic(requests_session=session).get_album(album_id)
    cover = _thumbnail(data)
    tracks = []
    for raw in data.get('tracks') or []:
        if not isinstance(raw, dict):
            continue
        track = _normalise(raw)
        if track:
            track['thumbnail'] = track['thumbnail'] or cover
            tracks.append(track)
    return {'id': album_id, 'title': data.get('title') or '', 'year': str(data.get('year') or ''),
            'thumbnail': cover, 'tracks': tracks}


def recommendations(seed_ids, playlist_ids=None):
    seeds = list(dict.fromkeys(x for x in seed_ids if isinstance(x, str) and VIDEO_ID.fullmatch(x)))[:3]
    if not seeds:
        raise ValueError('Для радио нужен хотя бы один трек YouTube')
    warning = None
    if playlist_ids:
        if len(playlist_ids) > 100:
            warning = 'В плейлисте больше 100 треков; использована выборка из трёх'
        elif len(playlist_ids) > 1 and all(isinstance(x, str) and VIDEO_ID.fullmatch(x) for x in playlist_ids):
            try:
                group = _playlist_radio(playlist_ids)
                seen, tracks = set(playlist_ids), []
                for item in group:
                    track = _normalise(item)
                    if track and track['id'] not in seen:
                        tracks.append(track)
                        seen.add(track['id'])
                        if len(tracks) == 60:
                            break
                if tracks:
                    return {'tracks': tracks, 'strategy': 'temporary_playlist', 'warning': None}
                warning = 'Временная копия не дала новых треков; использована выборка'
            except Exception:
                warning = 'Временную копию не удалось подтвердить; использована выборка'
    results, failures = [], []
    with concurrent.futures.ThreadPoolExecutor(max_workers=len(seeds)) as pool:
        futures = [pool.submit(_radio_for_seed, seed) for seed in seeds]
        for future in futures:
            try:
                results.append(future.result())
            except Exception as error:
                failures.append(str(error))
                results.append([])
    if not any(results):
        raise RuntimeError('YouTube Music не вернул рекомендации' + (': ' + failures[0] if failures else ''))
    # Interleave different seeds instead of allowing the first one to dominate.
    seen, tracks = set(seeds), []
    for row in range(max(map(len, results))):
        for group in results:
            if row >= len(group):
                continue
            track = _normalise(group[row])
            if track and track['id'] not in seen:
                tracks.append(track)
                seen.add(track['id'])
                if len(tracks) >= 60:
                    return {'tracks': tracks, 'strategy': 'multi_seed', 'warning': warning}
    return {'tracks': tracks, 'strategy': 'multi_seed', 'warning': warning}


def home_recommendations(seed_ids):
    seeds = list(dict.fromkeys(x for x in seed_ids if isinstance(x, str) and VIDEO_ID.fullmatch(x)))[:3]
    if seeds:
        try:
            result = recommendations(seeds)
            if result['tracks']:
                return {'tracks': result['tracks'][:24], 'kind': 'personal'}
        except Exception:
            pass
    with TimedSession() as session:
        api = YTMusic(requests_session=session)
        charts = api.get_charts(country='ZZ')
        playlists = charts.get('videos') or []
        for playlist in playlists[:2]:
            playlist_id = playlist.get('playlistId') if isinstance(playlist, dict) else None
            if not isinstance(playlist_id, str):
                continue
            try:
                data = api.get_playlist(playlist_id, limit=24)
                seen, tracks = set(), []
                for item in data.get('tracks', []):
                    track = _normalise(item) if isinstance(item, dict) else None
                    if track and track['id'] not in seen:
                        tracks.append(track)
                        seen.add(track['id'])
                    if len(tracks) >= 24:
                        break
                if tracks:
                    return {'tracks': tracks, 'kind': 'charts'}
            except Exception:
                continue
    raise RuntimeError('Не удалось получить рекомендации YouTube Music')


def _clean_lyrics_title(title, artist):
    title = re.sub(r'\s*[\[(][^\])]*(?:official|music video|lyric|lyrics|audio|visuali[sz]er|клип|текст песни)[^\])]*[\])]\s*', ' ', title, flags=re.I)
    parts = re.split(r'\s+[-–—]\s+', title, maxsplit=1)
    if len(parts) == 2 and (difflib.SequenceMatcher(None, parts[0].casefold(), artist.casefold()).ratio() >= .65
                            or artist.casefold().split(' ')[0] in parts[0].casefold()):
        title = parts[1]
    return ' '.join(title.split()).strip()


def _name_key(value):
    return ''.join(c for c in value.casefold() if c.isalnum())


def _parse_lrc(text):
    result = []
    for line in text.splitlines():
        stamps = list(re.finditer(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]', line))
        if not stamps:
            continue
        words = line[stamps[-1].end():].strip()
        if not words:
            continue
        for stamp in stamps:
            fraction = (stamp.group(3) or '').ljust(3, '0')
            start = (int(stamp.group(1)) * 60 + int(stamp.group(2))) * 1000 + int(fraction or 0)
            result.append({'text': words, 'startMs': start})
    return sorted(result, key=lambda line: line['startMs'])


def _lrclib_lyrics(title, artist, duration):
    if not isinstance(title, str) or not isinstance(artist, str) or not title.strip() or not artist.strip():
        return None
    if not isinstance(duration, (int, float)) or isinstance(duration, bool) or not 1 <= duration <= 3600:
        return None
    title = _clean_lyrics_title(title[:250], artist[:200])
    artist = re.sub(r'\s+-\s+Topic$', '', artist[:200], flags=re.I).strip()
    if not _name_key(title) or not _name_key(artist):
        return None
    with TimedSession() as session:
        response = session.get('https://lrclib.net/api/get', params={'track_name': title, 'artist_name': artist, 'duration': round(duration)},
                               headers={'User-Agent': 'Groove/0.1 (music player)'})
        if response.status_code != 200:
            return None
        data = response.json()
    if not isinstance(data, dict):
        return None
    actual_title = data.get('trackName') or ''
    actual_artist = data.get('artistName') or ''
    actual_duration = data.get('duration')
    if not isinstance(actual_title, str) or not isinstance(actual_artist, str) or not isinstance(actual_duration, (int, float)):
        return None
    if abs(actual_duration - duration) > 3 or difflib.SequenceMatcher(None, _name_key(title), _name_key(actual_title)).ratio() < .82 or \
       difflib.SequenceMatcher(None, _name_key(artist), _name_key(actual_artist)).ratio() < .7:
        return None
    synced = data.get('syncedLyrics')
    lines = _parse_lrc(synced) if isinstance(synced, str) else []
    if not lines:
        return None
    return {'lyrics': '\n'.join(line['text'] for line in lines), 'lines': lines, 'source': 'LRCLIB', 'synced': True}


def track_lyrics(video_id, title='', artist='', duration=None):
    if not isinstance(video_id, str) or not VIDEO_ID.fullmatch(video_id):
        raise ValueError('Некорректный ID трека')
    data, failure = None, None
    try:
        with TimedSession() as session:
            api = YTMusic(requests_session=session)
            watch = api.get_watch_playlist(videoId=video_id, limit=1)
            browse_id = watch.get('lyrics')
            data = api.get_lyrics(browse_id, timestamps=True) if isinstance(browse_id, str) and browse_id else None
    except Exception as error:
        failure = error
    if isinstance(data, dict) and data.get('hasTimestamps') and isinstance(data.get('lyrics'), list):
        lines = []
        for item in data['lyrics']:
            text = getattr(item, 'text', None)
            start = getattr(item, 'start_time', None)
            if isinstance(text, str) and text.strip() and isinstance(start, int) and start >= 0:
                lines.append({'text': text, 'startMs': start})
        if lines:
            lines.sort(key=lambda line: line['startMs'])
            return {'lyrics': '\n'.join(x['text'] for x in lines), 'lines': lines, 'source': data.get('source'), 'synced': True}
    try:
        synced = _lrclib_lyrics(title, artist, duration)
        if synced:
            return synced
    except Exception:
        pass
    if isinstance(data, dict) and isinstance(data.get('lyrics'), str):
        return {'lyrics': data['lyrics'], 'lines': [], 'source': data.get('source'), 'synced': False}
    if failure:
        raise RuntimeError('Не удалось загрузить текст песни') from failure
    return {'lyrics': None, 'lines': [], 'source': None, 'synced': False}


def run_json(payload):
    request = json.loads(payload)
    action = request.get('action', 'radio')
    if action == 'find_artists':
        name = request.get('name')
        if not isinstance(name, str) or not name.strip() or len(name) > 200:
            raise ValueError('Некорректное имя исполнителя')
        return json.dumps({'artists': find_artists(name.strip())}, ensure_ascii=False)
    if action == 'artist':
        return json.dumps(artist_profile(request.get('id', '')), ensure_ascii=False)
    if action == 'album':
        return json.dumps(album_profile(request.get('id', '')), ensure_ascii=False)
    if action == 'artist_songs':
        return json.dumps(artist_songs(request.get('id', '')), ensure_ascii=False)
    if action == 'artist_releases':
        return json.dumps(artist_releases(request.get('id', ''), request.get('params', ''), request.get('kind', 'albums')), ensure_ascii=False)
    if action == 'lyrics':
        return json.dumps(track_lyrics(request.get('id', ''), request.get('title', ''), request.get('artist', ''), request.get('duration')), ensure_ascii=False)
    if action == 'home':
        seeds = request.get('seeds', [])
        if not isinstance(seeds, list):
            raise ValueError('Некорректный запрос рекомендаций')
        return json.dumps(home_recommendations(seeds), ensure_ascii=False)
    if action != 'radio':
        raise ValueError('Неизвестная операция')
    seeds = request.get('seeds')
    if not isinstance(seeds, list):
        raise ValueError('Некорректный запрос радио')
    playlist = request.get('playlist')
    if playlist is not None and not isinstance(playlist, list):
        raise ValueError('Некорректный плейлист')
    return json.dumps(recommendations(seeds, playlist), ensure_ascii=False)
