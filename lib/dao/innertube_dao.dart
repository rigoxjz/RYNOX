import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// InnerTube WEB_REMIX HTTP transport DAO (ported from ytm-rs/src/ytmapi.rs).
class InnerTubeDao {
  static const String origin = 'https://music.youtube.com';
  static const String fallbackVersion = '1.20261006.10.00';
  static const String consentCookie = 'SOCS=CAISAiAD';
  static const String webUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
  static const Duration _refreshTtl = Duration(hours: 24);

  final http.Client _http;
  final String hl;
  final String gl;

  String _clientVersion = fallbackVersion;
  String _visitorData = '';
  int _fetchedAtEpochSecs = 0;
  int _lastFailEpochSecs = 0;
  String? _cookie;
  int _sessionIndex = 0;
  String? _pageId;
  Future<void>? _webRefreshInFlight;

  InnerTubeDao({
    http.Client? client,
    this.hl = 'es',
    this.gl = 'MX',
  }) : _http = client ?? http.Client();

  http.Client get httpClient => _http;

  bool get isSignedIn => _cookie != null && _cookie!.isNotEmpty;

  void setSession({
    required String cookie,
    int sessionIndex = 0,
    String? pageId,
    String? visitorData,
  }) {
    _cookie = cookie;
    _sessionIndex = sessionIndex;
    _pageId = pageId;
    if (visitorData != null && visitorData.isNotEmpty) {
      _visitorData = visitorData;
    }
  }

  void signOut() {
    _cookie = null;
    _sessionIndex = 0;
    _pageId = null;
  }

  Future<String> getVisitorData({bool fresh = false}) async {
    await _ensureWebMetadata(fresh: fresh);
    if (_visitorData.isEmpty) {
      throw Exception('No se pudo obtener visitorData de YouTube Music');
    }
    return _visitorData;
  }

  Future<void> _ensureWebMetadata({bool fresh = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (!fresh && _visitorData.isEmpty) {
      await _loadCache();
    }
    final isStale = fresh ||
        _visitorData.isEmpty ||
        (now - _fetchedAtEpochSecs) > _refreshTtl.inSeconds;
    final backingOff = (now - _lastFailEpochSecs) < 30;
    if (!isStale || (backingOff && !fresh)) return;

    _webRefreshInFlight ??= _readWebPage().whenComplete(() {
      _webRefreshInFlight = null;
    });
    await _webRefreshInFlight;
  }

  Future<void> _readWebPage() async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final resp = await _http.get(
        Uri.parse(origin),
        headers: {
          'User-Agent': webUserAgent,
          'Cookie': consentCookie,
        },
      ).timeout(const Duration(seconds: 20));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        _lastFailEpochSecs = now;
        return;
      }

      String? vd;
      final setCookie = resp.headers['set-cookie'];
      if (setCookie != null) {
        final match = RegExp(r'__Secure-YEC=([^;]+)').firstMatch(setCookie);
        if (match != null && match.group(1)!.isNotEmpty) {
          vd = match.group(1);
        }
      }
      final html = resp.body;
      vd ??= _between(html, '"VISITOR_DATA":"', '"');
      final ver = _between(html, '"INNERTUBE_CLIENT_VERSION":"', '"') ??
          _between(html, '"INNERTUBE_CONTEXT_CLIENT_VERSION":"', '"') ??
          fallbackVersion;

      if (vd != null && vd.isNotEmpty) {
        _visitorData = vd;
        _clientVersion = ver;
        _fetchedAtEpochSecs = now;
        await _saveCache();
      }
    } catch (_) {
      _lastFailEpochSecs = now;
    }
  }

  Future<File?> _cacheFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}/ytmapi.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadCache() async {
    try {
      final file = await _cacheFile();
      if (file == null || !await file.exists()) return;
      final map = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      _clientVersion = (map['version'] as String?) ?? fallbackVersion;
      _visitorData = (map['visitor_data'] as String?) ?? '';
      _fetchedAtEpochSecs = (map['at'] as num?)?.toInt() ?? 0;
    } catch (_) {}
  }

  Future<void> _saveCache() async {
    try {
      final file = await _cacheFile();
      if (file == null) return;
      await file.writeAsString(jsonEncode({
        'version': _clientVersion,
        'visitor_data': _visitorData,
        'at': _fetchedAtEpochSecs,
      }));
    } catch (_) {}
  }

  /// POST /youtubei/v1/{endpoint}?prettyPrint=false with automatic retry & jitter.
  Future<Map<String, dynamic>> call(
    String endpoint,
    Map<String, dynamic> body, {
    bool auth = false,
    String? overrideHl,
  }) async {
    const backoffsMs = [500, 1500, 3000];
    final rng = Random();
    Object? lastError;

    for (var attempt = 0; attempt <= backoffsMs.length; attempt++) {
      final fresh = attempt == backoffsMs.length;
      try {
        return await _callOnce(
          endpoint,
          body,
          auth: auth && isSignedIn,
          fresh: fresh,
          overrideHl: overrideHl,
        );
      } on InnerTubeHttpException catch (e) {
        lastError = e;
        final retryable =
            e.status == 400 || e.status == 403 || e.status == 429 || e.status >= 500;
        if (!retryable || attempt == backoffsMs.length) rethrow;
        final delayMs = backoffsMs[attempt] + rng.nextInt(300);
        await Future<void>.delayed(Duration(milliseconds: delayMs));
      } catch (e) {
        lastError = e;
        if (attempt == backoffsMs.length) rethrow;
        final delayMs = backoffsMs[attempt] + rng.nextInt(300);
        await Future<void>.delayed(Duration(milliseconds: delayMs));
      }
    }
    throw lastError ?? Exception('InnerTube request failed: $endpoint');
  }

  Future<Map<String, dynamic>> _callOnce(
    String endpoint,
    Map<String, dynamic> body, {
    required bool auth,
    required bool fresh,
    String? overrideHl,
  }) async {
    await _ensureWebMetadata(fresh: fresh);
    final now = DateTime.now();
    final payload = Map<String, dynamic>.from(body);
    payload['context'] = {
      'client': {
        'clientName': 'WEB_REMIX',
        'clientVersion': _clientVersion,
        'platform': 'DESKTOP',
        'originalUrl': origin,
        'visitorData': _visitorData,
        'hl': overrideHl ?? hl,
        'gl': gl,
        'utcOffsetMinutes': now.timeZoneOffset.inMinutes,
      },
      'request': {'useSsl': true},
      'user': {'lockedSafetyMode': false},
    };

    final headers = <String, String>{
      'User-Agent': webUserAgent,
      'Origin': origin,
      'X-Origin': origin,
      'Referer': origin,
      'X-YouTube-Client-Name': '67',
      'X-YouTube-Client-Version': _clientVersion,
      'Content-Type': 'application/json',
      if (_visitorData.isNotEmpty) 'X-Goog-Visitor-Id': _visitorData,
    };

    if (auth && _cookie != null) {
      headers['Cookie'] = _cookie!;
      headers['Authorization'] = _buildSapisidHash(_cookie!, origin);
      headers['X-Goog-AuthUser'] = _sessionIndex.toString();
      if (_pageId != null && _pageId!.isNotEmpty) {
        headers['X-Goog-PageId'] = _pageId!;
      }
    } else {
      headers['Cookie'] = consentCookie;
    }

    final uri = Uri.parse('$origin/youtubei/v1/$endpoint?prettyPrint=false');
    final resp = await _http
        .post(uri, headers: headers, body: jsonEncode(payload))
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      String msg = '';
      try {
        final errJson = jsonDecode(resp.body) as Map<String, dynamic>;
        msg = (errJson['error']?['message'] as String?) ?? '';
      } catch (_) {}
      throw InnerTubeHttpException(resp.statusCode, msg);
    }

    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  /// Computes SAPISIDHASH / SAPISID1PHASH / SAPISID3PHASH header.
  String _buildSapisidHash(String cookieHeader, String targetOrigin) {
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final cookies = <String, String>{};
    for (final kv in cookieHeader.split(';')) {
      final idx = kv.indexOf('=');
      if (idx > 0) {
        cookies[kv.substring(0, idx).trim()] = kv.substring(idx + 1).trim();
      }
    }
    const schemes = [
      ('SAPISIDHASH', 'SAPISID'),
      ('SAPISID1PHASH', '__Secure-1PAPISID'),
      ('SAPISID3PHASH', '__Secure-3PAPISID'),
    ];
    final parts = <String>[];
    for (final (scheme, key) in schemes) {
      final val = cookies[key];
      if (val != null && val.isNotEmpty) {
        final digest = sha1.convert(utf8.encode('$ts $val $targetOrigin'));
        parts.add('$scheme ${ts}_$digest');
      }
    }
    return parts.join(' ');
  }

  static String? _between(String src, String start, String end) {
    final i = src.indexOf(start);
    if (i < 0) return null;
    final from = i + start.length;
    final j = src.indexOf(end, from);
    if (j < 0) return null;
    return src.substring(from, j);
  }
}

class InnerTubeHttpException implements Exception {
  final int status;
  final String message;

  const InnerTubeHttpException(this.status, this.message);

  @override
  String toString() =>
      message.isEmpty ? 'HTTP $status' : 'HTTP $status: $message';
}

