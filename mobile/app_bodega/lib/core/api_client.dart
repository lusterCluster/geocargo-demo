import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

class ApiException implements Exception {
  ApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;
  @override
  String toString() => 'ApiException($statusCode): $message';
}

class ApiClient {
  ApiClient({required this.baseUrl, required this.tenantCode});

  final String baseUrl;
  final String tenantCode;

  final _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  String? _accessToken;
  DateTime? _accessExpiry;
  String? _cachedDeviceId;
  String? _userAgent;

  Future<Map<String, String>> _headers({String? idempotencyKey}) async {
    await _ensureToken();
    _userAgent ??= await _buildUserAgent();

    return {
      'content-type': 'application/json',
      'x-tenant': tenantCode,
      'user-agent': _userAgent!,
      if (_accessToken != null) 'authorization': 'Bearer $_accessToken',
      if (idempotencyKey != null) 'idempotency-key': idempotencyKey,
    };
  }

  Future<Map<String, dynamic>> post(
    String path, {
    required Map<String, Object?> body,
    String? idempotencyKey,
  }) async {
    final res = await http
        .post(Uri.parse('$baseUrl$path'),
            headers: await _headers(idempotencyKey: idempotencyKey), body: jsonEncode(body))
        .timeout(const Duration(seconds: 25));

    if (res.statusCode == 401) {
      await _refresh();
      return post(path, body: body, idempotencyKey: idempotencyKey);
    }
    if (res.statusCode >= 400) throw ApiException(res.statusCode, _errorMessage(res.body));
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> get(String path) async {
    final res = await http
        .get(Uri.parse('$baseUrl$path'), headers: await _headers())
        .timeout(const Duration(seconds: 20));

    if (res.statusCode == 401) {
      await _refresh();
      return get(path);
    }
    if (res.statusCode >= 400) throw ApiException(res.statusCode, _errorMessage(res.body));
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<void> upload(String path, String filePath) async {
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl$path'))
      ..headers.addAll(await _headers())
      ..headers.remove('content-type')
      ..files.add(await http.MultipartFile.fromPath('files', filePath));

    final res = await request.send().timeout(const Duration(seconds: 60));
    if (res.statusCode >= 400) throw ApiException(res.statusCode, 'No se pudo subir la foto');
  }

  Future<void> signIn(String email, String password) async {
    final res = await http.post(
      Uri.parse('$baseUrl/auth/login'),
      headers: {'content-type': 'application/json', 'x-tenant': tenantCode},
      body: jsonEncode({'email': email, 'password': password, 'scope': 'warehouse'}),
    );
    if (res.statusCode >= 400) throw ApiException(res.statusCode, _errorMessage(res.body));

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    _accessToken = data['accessToken'] as String;
    _accessExpiry = DateTime.now().add(Duration(seconds: (data['expiresIn'] as num).toInt() - 60));
    await _storage.write(key: 'refresh_token', value: data['refreshToken'] as String);
  }

  Future<void> signOut() async {
    _accessToken = null;
    _accessExpiry = null;
    await _storage.deleteAll();
  }

  Future<void> deleteAccount() async {
    await post('/auth/account/delete', body: const {});
    await signOut();
  }

  Future<String> deviceId() async {
    if (_cachedDeviceId != null) return _cachedDeviceId!;
    var stored = await _storage.read(key: 'device_id');
    if (stored == null) {
      final info = DeviceInfoPlugin();
      stored = Platform.isAndroid
          ? (await info.androidInfo).id
          : (await info.iosInfo).identifierForVendor ?? 'ios-desconocido';
      await _storage.write(key: 'device_id', value: stored);
    }
    return _cachedDeviceId = stored;
  }

  Future<void> _ensureToken() async {
    if (_accessToken != null && _accessExpiry != null && DateTime.now().isBefore(_accessExpiry!)) return;
    await _refresh();
  }

  Future<void> _refresh() async {
    final refresh = await _storage.read(key: 'refresh_token');
    if (refresh == null) throw ApiException(401, 'Sesion no iniciada');

    final res = await http.post(
      Uri.parse('$baseUrl/auth/refresh'),
      headers: {'content-type': 'application/json', 'x-tenant': tenantCode},
      body: jsonEncode({'refreshToken': refresh}),
    );

    if (res.statusCode >= 400) {
      await _storage.deleteAll();
      throw ApiException(401, 'Sesion expirada, vuelve a entrar');
    }

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    _accessToken = data['accessToken'] as String;
    _accessExpiry = DateTime.now().add(Duration(seconds: (data['expiresIn'] as num).toInt() - 60));
    await _storage.write(key: 'refresh_token', value: data['refreshToken'] as String);
  }

  Future<String> _buildUserAgent() async {
    final info = await PackageInfo.fromPlatform();
    return 'GerocargoBodega/${info.version}+${info.buildNumber} (${Platform.operatingSystem})';
  }

  String _errorMessage(String body) {
    try {
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      final message = parsed['message'];
      return message is List ? message.join(', ') : message?.toString() ?? 'Error del servidor';
    } catch (_) {
      return 'Error del servidor';
    }
  }
}
