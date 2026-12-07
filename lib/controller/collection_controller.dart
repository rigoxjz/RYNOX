import 'package:flutter/foundation.dart';

import '../dao/ytm_dao.dart';
import '../dto/track_dto.dart';

class CollectionController extends ChangeNotifier {
  final YtmDao _ytmDao;

  CollectionDto? _collection;
  ArtistPageDto? _artist;
  bool _loading = false;
  String? _error;

  CollectionController(this._ytmDao);

  CollectionDto? get collection => _collection;
  ArtistPageDto? get artist => _artist;
  bool get loading => _loading;
  String? get error => _error;

  Future<void> loadCollection(String browseId, {required bool isAlbum}) async {
    _loading = true;
    _error = null;
    _collection = null;
    notifyListeners();
    try {
      _collection = await _ytmDao.fetchCollection(browseId, isAlbum: isAlbum);
    } catch (e) {
      _error = _friendlyError(e);
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> loadArtist(String browseId) async {
    _loading = true;
    _error = null;
    _artist = null;
    notifyListeners();
    try {
      _artist = await _ytmDao.fetchArtist(browseId);
    } catch (e) {
      _error = _friendlyError(e);
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  static String _friendlyError(Object e) {
    final msg = e.toString();
    if (msg.contains('SocketException') ||
        msg.contains('Failed host lookup') ||
        msg.contains('ClientException') ||
        msg.contains('TimeoutException') ||
        msg.contains('HandshakeException')) {
      return 'Sin conexión a internet. Conéctate para cargar el perfil completo.';
    }
    return 'No se pudo cargar el contenido. Intenta de nuevo.';
  }
}

