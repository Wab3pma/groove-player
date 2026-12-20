import 'package:flutter_test/flutter_test.dart';
import 'package:volnaya/artist_source.dart';

void main() {
  test('recognizes channel IDs from current and legacy subscriptions', () {
    const id = 'UCwZEU0wAwIyZb4x5G_KJp2w';
    expect(ArtistSource.channelId({'artistId': id}), id);
    expect(
      ArtistSource.channelId({'url': 'https://music.youtube.com/channel/$id'}),
      id,
    );
    expect(
      ArtistSource.channelId({'url': 'https://malicious.example/channel/$id'}),
      isNull,
    );
    expect(ArtistSource.channelId({'name': 'Unknown'}), isNull);
  });
}
