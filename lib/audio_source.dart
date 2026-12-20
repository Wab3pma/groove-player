/// A short-lived network stream and the headers required to access it.
class AudioSource {
  AudioSource(this.url, {Map<String, String> headers = const {}, this.client})
    : headers = Map.unmodifiable(headers);

  final String url;
  final Map<String, String> headers;
  final String? client;
}
