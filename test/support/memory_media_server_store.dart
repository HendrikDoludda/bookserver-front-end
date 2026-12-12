import 'package:bookserver/data/media/media_server_store.dart';

/// Keeps the media servers in memory, where a test can set and read them.
class MemoryMediaServerStore implements MediaServerStore {
  MemoryMediaServerStore([this.stored]);

  StoredMediaServers? stored;

  @override
  Future<StoredMediaServers?> read() async => stored;

  @override
  Future<void> write(StoredMediaServers servers) async => stored = servers;

  @override
  Future<void> delete() async => stored = null;
}
