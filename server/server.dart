import 'bin/server.dart' as entry;

/// Entry-point wrapper preserved so `dart run server/server.dart` keeps working
/// when executed with Shelf packages resolved from `server/`.
Future<void> main() => entry.main();
