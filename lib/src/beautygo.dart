/// BeautyGo behind your own screens: a client of Technas' partner door.
///
/// Every call goes to Technas with your Console secret and, for a signed-in person, her
/// Technas Accounts access token. Nothing reaches BeautyGo directly and nothing is decided
/// here. All journeys are in PREVIEW: the routes are specified, not open yet (`not_found`).
library;

import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' show Random;

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'beautygo_routes.dart';

export 'beautygo_routes.dart' show beautygoRoutes;

const beautygoDefaultBaseUrl = 'https://pay-api.technas.fr';
const beautygoSignatureHeader = 'x-technas-beautygo-signature';
const _version = '0.2.0';

/// [code] is stable; [status] is the HTTP status when the server answered (0 before any call).
class BeautygoException implements Exception {
  BeautygoException(this.code, this.message, {this.status = 0});
  final String code;
  final String message;
  final int status;
  @override
  String toString() => 'BeautygoException($code): $message';
}

BeautygoException _invalid(String message) => BeautygoException('invalid_request', message);

final _secretRe = RegExp(r'^tps_(live|test)_([^.\s]+)\.([^.\s]+)$');
final _idRe = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
final _tokenRe = RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$');
final _codeRe = RegExp(r'^\d{6}$');
final _unsafePathRe = RegExp(r'\.\.|//|%2[fe]|%5c|\\|[\x00-\x1f\x7f]|[?#]', caseSensitive: false);
final _paramRe = RegExp(r'\{[^{}]+\}');
final _manyRe = RegExp(r'^\{[^{}]+\+\}$');
final _httpsRe = RegExp(r'^https://[^\s/]+(/\S*)?$');
final _offsetRe = RegExp(r'(Z|[+-]\d{2}:\d{2})$');
const _venues = ['home', 'salon', 'provider_home'];
const _rails = ['card', 'mobile_money'];
const _toleranceSeconds = 300;

String _id(Object? value, String name) {
  if (value is! String || !_idRe.hasMatch(value)) throw _invalid('$name: invalid identifier');
  return value;
}

String _instant(Object? value, String name) {
  if (value is DateTime) {
    if (!value.isUtc) throw _invalid('$name: a UTC DateTime, or an ISO 8601 text with its offset');
    return value.toIso8601String();
  }
  if (value is String && _offsetRe.hasMatch(value) && DateTime.tryParse(value) != null) return value;
  throw _invalid('$name: an ISO 8601 instant with its offset');
}

String _https(Object? value, String name) {
  if (value is! String || !_httpsRe.hasMatch(value)) throw _invalid('$name: an https URL');
  return value;
}

RegExp _pattern(String template) {
  final parts = template.split('/').skip(1).map((segment) {
    if (_manyRe.hasMatch(segment)) return '.+';
    return segment.split(_paramRe).map(RegExp.escape).join('[^/]+');
  });
  return RegExp('^/${parts.join('/')}\$');
}

final List<({String template, Set<String> methods, bool literal, RegExp pattern})> _routes = [
  for (final (template, methods) in beautygoRoutes)
    (template: template, methods: methods.split(' ').toSet(), literal: !template.contains('{'), pattern: _pattern(template)),
];

String _clean(String path) => path.length > 1 && path.endsWith('/') ? path.substring(0, path.length - 1) : path;

/// The catalogue route a call would use, or `null`. A literal route wins over a route with
/// parameters. The server holds the same closed list.
String? beautygoRouteFor(String method, Object? path) {
  final verb = method.toUpperCase();
  if (path is! String || _unsafePathRe.hasMatch(path)) return null;
  final clean = _clean(path);
  final candidates = _routes.where((r) => r.methods.contains(verb)).toList();
  for (final r in candidates) {
    if (r.literal && r.template == clean) return r.template;
  }
  for (final r in candidates) {
    if (!r.literal && r.pattern.hasMatch(clean)) return r.template;
  }
  return null;
}

typedef _Mine = Future<Object?> Function(String method, String path,
    {Map<String, Object?>? query, Object? body, String? idempotencyKey});

Map<String, Object?> _map(Object? raw) => raw is Map ? raw.cast<String, Object?>() : <String, Object?>{};

/// The person's BeautyGo account as your app sees it.
class BeautygoProfile {
  BeautygoProfile._(Map<String, Object?> raw)
      : id = raw['id'] as String?,
        name = raw['name'] as String?,
        email = raw['email'] as String?,
        phone = raw['phone'] as String?,
        locale = raw['locale'] as String?,
        created = raw['created'] == true,
        role = raw['role'] == 'provider' ? 'provider' : 'client',
        scope = raw['scope'] == 'account' ? 'account' : 'app';
  final String? id, name, email, phone, locale;
  final bool created;

  /// `provider`: a professional's or a salon's account. Otherwise `client`.
  final String role;

  /// `app`: only what your app created. `account`: the whole account.
  final String scope;
}

class BeautygoMe {
  BeautygoMe._(this._mine);
  final _Mine _mine;

  Future<BeautygoProfile> get() async => BeautygoProfile._(_map(await _mine('GET', '/me')));

  Future<BeautygoProfile> update({String? name, String? locale}) async {
    final body = {if (name != null) 'name': name, if (locale != null) 'locale': locale};
    if (body.isEmpty) throw _invalid('update: give name or locale');
    return BeautygoProfile._(_map(await _mine('PATCH', '/me', body: body)));
  }

  /// Removes the link between your app and the account. The account itself stays.
  Future<void> unlink() async {
    await _mine('DELETE', '/me');
  }
}

/// Consent for an account that existed before your app: BeautyGo e-mails a one-time code;
/// the person types it in YOUR interface.
class BeautygoLink {
  BeautygoLink._(this._mine);
  final _Mine _mine;

  Future<({bool sent, String channel})> request() async {
    final raw = _map(await _mine('POST', '/link', body: const <String, Object?>{}));
    return (sent: raw['sent'] == true, channel: raw['channel'] is String ? raw['channel'] as String : 'email');
  }

  Future<BeautygoProfile> confirm(String code) async {
    if (!_codeRe.hasMatch(code)) throw _invalid('code: the 6 digits received by e-mail');
    return BeautygoProfile._(_map(await _mine('POST', '/link/confirm', body: {'code': code})));
  }
}

class BeautygoBookings {
  BeautygoBookings._(this._mine);
  final _Mine _mine;

  /// [startAt]: a UTC [DateTime] or an ISO 8601 text with its offset. One idempotency key per
  /// attempt: sending the same call again never books twice.
  Future<Map<String, Object?>> create({
    required String providerId,
    required String serviceId,
    required Object startAt,
    String? venue,
    String? addressId,
    String? notes,
    String? promoCode,
    String? idempotencyKey,
  }) async {
    if (venue != null && !_venues.contains(venue)) throw _invalid('venue: one of ${_venues.join(', ')}');
    if (notes != null && notes.length > 1000) throw _invalid('notes: 1000 characters at most');
    final body = <String, Object?>{
      'provider_id': _id(providerId, 'providerId'),
      'service_id': _id(serviceId, 'serviceId'),
      'start_at': _instant(startAt, 'startAt'),
      if (venue != null) 'venue': venue,
      if (addressId != null) 'address_id': _id(addressId, 'addressId'),
      if (notes != null) 'notes': notes,
      if (promoCode != null) 'promo_code': promoCode,
    };
    final key = idempotencyKey == null ? _randomKey() : _id(idempotencyKey, 'idempotencyKey');
    return _map(await _mine('POST', '/bookings', body: body, idempotencyKey: key));
  }

  Future<Map<String, Object?>> list({String? status, int? limit, String? cursor}) async {
    if (status != null && !const ['upcoming', 'past', 'cancelled'].contains(status)) {
      throw _invalid('status: upcoming, past or cancelled');
    }
    if (limit != null && (limit < 1 || limit > 50)) throw _invalid('limit: between 1 and 50');
    return _map(await _mine('GET', '/bookings', query: {'status': status, 'limit': limit, 'cursor': cursor}));
  }

  Future<Map<String, Object?>> get(String bookingId) async =>
      _map(await _mine('GET', '/bookings/${_id(bookingId, 'bookingId')}'));

  Future<Map<String, Object?>> cancel(String bookingId, {String? reason}) async =>
      _map(await _mine('POST', '/bookings/${_id(bookingId, 'bookingId')}/cancel',
          body: {if (reason != null && reason.isNotEmpty) 'reason': reason}));

  Future<Map<String, Object?>> reschedule(String bookingId, {required Object startAt}) async =>
      _map(await _mine('POST', '/bookings/${_id(bookingId, 'bookingId')}/reschedule',
          body: {'start_at': _instant(startAt, 'startAt')}));

  /// The page where she pays the deposit, then comes back to YOUR site. The deposit is paid
  /// once BeautyGo says so, never on the return alone.
  Future<Map<String, Object?>> payDeposit(String bookingId,
      {required String returnUrl, String? cancelUrl, String? rail}) async {
    if (rail != null && !_rails.contains(rail)) throw _invalid('rail: one of ${_rails.join(', ')}');
    final body = <String, Object?>{
      'return_url': _https(returnUrl, 'returnUrl'),
      if (cancelUrl != null) 'cancel_url': _https(cancelUrl, 'cancelUrl'),
      if (rail != null) 'rail': rail,
    };
    return _map(await _mine('POST', '/bookings/${_id(bookingId, 'bookingId')}/deposit', body: body));
  }
}

/// The account's own BeautyGo API: the routes the BeautyGo apps call, bodies and answers as
/// they are. Needs `scope == 'account'`; a test secret reads only.
class BeautygoApi {
  BeautygoApi._(this._mine);
  final _Mine _mine;

  Future<Object?> request(String method, String path, {Map<String, Object?>? query, Object? body}) async {
    final verb = method.toUpperCase();
    if (beautygoRouteFor(verb, path) == null) {
      throw _invalid('$verb $path: not in the BeautyGo route catalogue (see beautygoRoutes)');
    }
    if (body != null && (verb == 'GET' || !(body is Map || body is List))) {
      throw _invalid('body: a JSON object or array, never with GET');
    }
    return _mine(verb, '/api${_clean(path)}', query: query, body: body);
  }

  Future<Object?> get(String path, {Map<String, Object?>? query}) => request('GET', path, query: query);
  Future<Object?> post(String path, {Object? body, Map<String, Object?>? query}) =>
      request('POST', path, body: body ?? const <String, Object?>{}, query: query);
  Future<Object?> put(String path, {Object? body, Map<String, Object?>? query}) =>
      request('PUT', path, body: body ?? const <String, Object?>{}, query: query);
  Future<Object?> patch(String path, {Object? body, Map<String, Object?>? query}) =>
      request('PATCH', path, body: body ?? const <String, Object?>{}, query: query);
  Future<Object?> delete(String path, {Map<String, Object?>? query}) => request('DELETE', path, query: query);
}

/// Everything one signed-in person does: a client, a professional or a salon.
class BeautygoSession {
  BeautygoSession._(_Mine mine)
      : me = BeautygoMe._(mine),
        link = BeautygoLink._(mine),
        bookings = BeautygoBookings._(mine),
        api = BeautygoApi._(mine);
  final BeautygoMe me;
  final BeautygoLink link;
  final BeautygoBookings bookings;
  final BeautygoApi api;
}

class BeautygoEvent {
  BeautygoEvent._(this.id, this.type, this.createdAt, this.data);
  final String? id, type, createdAt;
  final Map<String, Object?> data;
}

String _randomKey() {
  final random = Random.secure();
  return List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
}

class Beautygo {
  Beautygo({String? secret, String baseUrl = beautygoDefaultBaseUrl, http.Client? httpClient, DateTime Function()? now})
      : _secret = secret,
        _baseUrl = baseUrl.replaceFirst(RegExp(r'/+$'), ''),
        _http = httpClient,
        _now = now ?? DateTime.now;

  final String? _secret;
  final String _baseUrl;
  final http.Client? _http;
  final DateTime Function() _now;

  // Read at the first call: building the client without environment variables breaks nothing.
  late final ({String mode, String apiKey, String webhookSecret}) _keys = () {
    final match = _secretRe.firstMatch(_secret ?? Platform.environment['TECHNAS_SECRET'] ?? '');
    if (match == null) {
      throw BeautygoException('missing_secret', 'TECHNAS_SECRET: the secret from the Technas Console (tps_live_… or tps_test_…)');
    }
    return (mode: match.group(1)!, apiKey: match.group(2)!, webhookSecret: match.group(3)!);
  }();

  bool get testMode => _keys.mode == 'test';

  Future<Object?> _call(String method, String path,
      {Map<String, Object?>? query, Object? body, String? userToken, String? idempotencyKey}) async {
    final parameters = <String, String>{
      for (final entry in (query ?? const <String, Object?>{}).entries)
        if (entry.value != null && '${entry.value}'.isNotEmpty) entry.key: '${entry.value}',
    };
    var uri = Uri.parse('$_baseUrl/v1/beautygo$path');
    if (parameters.isNotEmpty) uri = uri.replace(queryParameters: parameters);
    final request = http.Request(method, uri)
      ..headers['Authorization'] = 'Bearer ${_keys.apiKey}'
      ..headers['User-Agent'] = 'technas-dart/$_version beautygo';
    if (userToken != null) request.headers['X-Technas-User-Token'] = userToken;
    if (idempotencyKey != null) request.headers['Idempotency-Key'] = idempotencyKey;
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final client = _http ?? http.Client();
    http.Response response;
    try {
      response = await http.Response.fromStream(await client.send(request));
    } on BeautygoException {
      rethrow;
    } catch (_) {
      throw BeautygoException('unavailable', 'Technas could not be reached');
    } finally {
      if (_http == null) client.close();
    }
    Object? data;
    try {
      data = response.body.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      data = null;
    }
    if (response.statusCode >= 400) {
      final answer = _map(data);
      throw BeautygoException(
          answer['code'] is String ? answer['code'] as String : (response.statusCode >= 500 ? 'unavailable' : 'request_refused'),
          answer['message'] is String ? answer['message'] as String : 'HTTP ${response.statusCode}',
          status: response.statusCode);
    }
    return data;
  }

  /// [userToken]: the access token YOUR app received from Technas Accounts.
  BeautygoSession asUser(String userToken) {
    if (!_tokenRe.hasMatch(userToken)) {
      throw _invalid('asUser(userToken): the access token your app received from Technas Accounts');
    }
    return BeautygoSession._((method, path, {query, body, idempotencyKey}) =>
        _call(method, path, query: query, body: body, userToken: userToken, idempotencyKey: idempotencyKey));
  }

  /// Checks the signature on the RAW body and gives the event back. Never trust a body you
  /// did not verify.
  BeautygoEvent verifyWebhook(String rawBody, String? signatureHeader) {
    BeautygoException refused(String message) => BeautygoException('invalid_signature', message);
    final match = RegExp(r'^t=(\d+),s=([0-9a-fA-F]+)$').firstMatch(signatureHeader ?? '');
    if (match == null) throw refused('Signature missing or malformed');
    final seconds = _now().millisecondsSinceEpoch ~/ 1000;
    if ((seconds - int.parse(match.group(1)!)).abs() > _toleranceSeconds) throw refused('Signature too old');
    final expected =
        Hmac(sha256, utf8.encode(_keys.webhookSecret)).convert(utf8.encode('${match.group(1)}.$rawBody')).toString();
    final given = match.group(2)!.toLowerCase();
    // Compares every character, whatever the first difference.
    var difference = expected.length ^ given.length;
    for (var i = 0; i < expected.length && i < given.length; i++) {
      difference |= expected.codeUnitAt(i) ^ given.codeUnitAt(i);
    }
    if (difference != 0) throw refused('Signature does not match');
    Object? event;
    try {
      event = jsonDecode(rawBody);
    } catch (_) {
      throw refused('Body is not JSON');
    }
    final map = _map(event);
    return BeautygoEvent._(map['id'] as String?, map['type'] as String?, map['created_at'] as String?, _map(map['data']));
  }
}
