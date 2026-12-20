import json
import os
import yt_dlp


def execute(action, value, directory, start=1, page_size=20, client=''):
    options = {'quiet': True, 'no_warnings': True, 'noplaylist': action != 'search', 'ignoreerrors': False}
    if action == 'search':
        options['extract_flat'] = True
        options['playlist_items'] = f'{start}:{start + page_size - 1}'
        value = value if value.startswith(('http://', 'https://')) else 'ytsearchall:' + value
    elif action == 'resolve':
        options['format'] = 'bestaudio[ext=m4a]/bestaudio/best'
        options.update({'socket_timeout': 12, 'retries': 1, 'extractor_retries': 1})
    elif action == 'download':
        options.update({'format': 'bestaudio[ext=m4a]/bestaudio/best', 'outtmpl': os.path.join(directory, '%(id)s.%(ext)s'), 'nopart': True})
    else:
        raise ValueError('Unknown action')
    if action in ('resolve', 'download') and client:
        if client not in ('default', 'android', 'ios', 'mweb'):
            raise ValueError('Unknown YouTube client')
        options['extractor_args'] = {'youtube': {'player_client': [client]}}
    with yt_dlp.YoutubeDL(options) as ydl:
        result = ydl.extract_info(value, download=action == 'download')
        if action == 'search':
            return json.dumps(ydl.sanitize_info(result), ensure_ascii=False)
        if action == 'resolve':
            return json.dumps({'url': result['url'], 'headers': result.get('http_headers') or {}})
        path = result.get('requested_downloads', [{}])[0].get('filepath') or ydl.prepare_filename(result)
        return json.dumps(path)
