import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

/// Random install ID. It is only used by community lyrics (to attribute your
/// own uploads and votes). It is NOT sent anywhere else.
class ClientIdDao {
  ClientIdDao._();

  static Future<String> loadOrCreate() async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final f = File('${appDir.path}/rynox_client_id.txt');
      if (await f.exists()) {
        final existing = (await f.readAsString()).trim();
        if (existing.length >= 8) return existing;
      }
      final generated = _uuidV4();
      await f.writeAsString(generated, flush: true);
      return generated;
    } catch (_) {
      return _uuidV4();
    }
  }

  static String _uuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
