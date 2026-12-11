/// Technas WhatsApp: your WhatsApp numbers and the conversation flow each one answers with.
///
/// ```dart
/// final whatsapp = TechnasWhatsApp();               // reads TECHNAS_SECRET
/// final lines = await whatsapp.lines.list();
/// final check = await whatsapp.flows.validate(flow);
/// if (check.valid) await whatsapp.flows.put(lines.lines.first.phoneNumberId, flow);
/// ```
///
/// A flow stays plain JSON (`Map<String, dynamic>`, French keys: `depart`, `mots`, `etapes`).
/// A `tps_test_` secret sees your test numbers plus the shared Technas pilot number.
library;

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:http/http.dart' as http;
import 'package:technas_accounts/technas_accounts.dart' show TechnasException;

const _defaultBaseUrl = 'https://pay-api.technas.fr';
const _sdkVersion = '0.1.0';
const _secretEnvs = ['TECHNAS_SECRET', 'TECHNAS_PAY_SECRET'];
final _secretRe = RegExp(r'^tps_(live|test)_([^.\s]+)\.([^.\s]+)$');
final _phoneNumberIdRe = RegExp(r'^[0-9]{5,30}$');

/// The flow refused by Technas (HTTP 422 `invalid_flow`): read [defects], fix, send again.
///
/// Still a [TechnasException]: `on TechnasException` catches it too.
class InvalidFlowException extends TechnasException {
  InvalidFlowException(String message, {required this.defects, int status = 422, List<dynamic> errors = const []})
      : super('invalid_flow', message, status: status, errors: errors);

  /// What is wrong with the flow, one sentence per defect.
  final List<String> defects;

  @override
  String toString() => 'InvalidFlowException(status $status): $message ${defects.join(' | ')}';
}

/// One WhatsApp number of your app, in the mode of your secret.
class WhatsAppLine {
  WhatsAppLine.fromJson(Map<String, dynamic> j)
      : phoneNumberId = '${j['phone_number_id']}',
        displayNumber = j['display_number'] as String?,
        pilot = j['pilot'] == true;

  /// The id every `flows` call takes (digits only).
  final String phoneNumberId;

  /// The number as people see it, e.g. `+228 90 00 00 00`.
  final String? displayNumber;

  /// The shared Technas pilot number (test mode only). Each app keeps its own flow on it.
  final bool pilot;
}

class WhatsAppLines {
  WhatsAppLines.fromJson(Map<String, dynamic> j)
      : lines = [for (final l in j['lines'] as List? ?? const []) WhatsAppLine.fromJson(l as Map<String, dynamic>)],
        pilotJoinCode = j['pilot_join_code'] as String?;

  final List<WhatsAppLine> lines;

  /// Test mode: a tester writes `test <pilotJoinCode>` to the pilot number to reach YOUR flow for 24 h.
  final String? pilotJoinCode;

  /// The pilot number, if your secret sees it.
  WhatsAppLine? get pilot => lines.where((l) => l.pilot).firstOrNull;
}

/// [valid] is false for a flow with defects: not an exception.
class FlowValidation {
  FlowValidation.fromJson(Map<String, dynamic> j)
      : valid = j['valid'] == true,
        defects = List<String>.from(j['defects'] as List? ?? const []);

  final bool valid;
  final List<String> defects;
}

/// The flow stored on a number. [flow] and [notUnderstood] are only filled by `flows.get`.
class FlowState {
  FlowState.fromJson(Map<String, dynamic> j)
      : phoneNumberId = '${j['phone_number_id']}',
        configured = j['configured'] == true,
        flow = j['flow'] is Map ? Map<String, dynamic>.from(j['flow'] as Map) : null,
        notUnderstood = j['not_understood'] as String?;

  final String phoneNumberId;
  final bool configured;
  final Map<String, dynamic>? flow;

  /// Sent when the flow does not understand a message. Null: the Technas default.
  final String? notUnderstood;
}

String _line(String phoneNumberId) {
  // Same answer as the server would give, without the call.
  if (!_phoneNumberIdRe.hasMatch(phoneNumberId)) {
    throw TechnasException('not_found', 'phoneNumberId is 5 to 30 digits');
  }
  return phoneNumberId;
}

class TechnasWhatsApp {
  /// [secret]: otherwise read from `TECHNAS_SECRET` (then `TECHNAS_PAY_SECRET`) at the first call.
  TechnasWhatsApp(
      {String? secret, String baseUrl = _defaultBaseUrl, http.Client? httpClient, Duration timeout = const Duration(seconds: 30)})
      : _rawSecret = secret,
        _baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _http = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _timeout = timeout {
    lines = WhatsAppLineCalls._(this);
    flows = WhatsAppFlows._(this);
  }

  final String? _rawSecret;
  final String _baseUrl;
  final http.Client _http;
  final bool _ownsClient;
  final Duration _timeout;
  ({String mode, String apiKey})? _parsed;

  late final WhatsAppLineCalls lines;
  late final WhatsAppFlows flows;

  ({String mode, String apiKey}) get _secret {
    final known = _parsed;
    if (known != null) return known;
    String? raw = _rawSecret;
    if (raw == null) {
      for (final name in _secretEnvs) {
        final value = Platform.environment[name];
        if (value != null && value.isNotEmpty) {
          raw = value;
          break;
        }
      }
    }
    final match = _secretRe.firstMatch(raw ?? '');
    // Never quote the value received: it would end up in logs.
    if (match == null) {
      throw TechnasException('invalid_secret', 'Technas secret missing or malformed. Check the ${_secretEnvs.first} variable.');
    }
    return _parsed = (mode: match.group(1)!, apiKey: match.group(2)!);
  }

  /// True with a `tps_test_` secret: test numbers and the pilot number.
  bool get testMode => _secret.mode == 'test';

  void close() {
    if (_ownsClient) _http.close();
  }

  Future<Map<String, dynamic>> _call(String method, String path, {Object? body}) async {
    final apiKey = _secret.apiKey;
    final request = http.Request(method, Uri.parse('$_baseUrl$path'))
      ..headers['Authorization'] = 'Bearer $apiKey'
      ..headers['User-Agent'] = 'technas-dart/$_sdkVersion whatsapp';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    http.Response response;
    try {
      response = await http.Response.fromStream(await _http.send(request).timeout(_timeout));
    } on TechnasException {
      rethrow;
    } catch (_) {
      throw TechnasException('unavailable', 'Technas could not be reached');
    }
    dynamic data;
    try {
      data = response.body.isEmpty ? null : jsonDecode(response.body);
    } on FormatException {
      data = null;
    }
    final status = response.statusCode;
    if (status >= 400) {
      if (data is Map && data['code'] != null) {
        final message = '${data['message'] ?? ''}';
        final errors = data['errors'] as List? ?? const [];
        if (data['code'] == 'invalid_flow') {
          throw InvalidFlowException(message,
              status: status, errors: errors, defects: [for (final d in data['defects'] as List? ?? const []) '$d']);
        }
        throw TechnasException('${data['code']}', message, status: status, errors: errors);
      }
      throw TechnasException(status >= 500 ? 'unavailable' : 'request_refused', 'HTTP $status', status: status);
    }
    if (data is! Map<String, dynamic>) throw TechnasException('unavailable', 'Unexpected answer from Technas', status: status);
    return data;
  }
}

/// `whatsapp.lines`: the numbers your secret sees.
class WhatsAppLineCalls {
  WhatsAppLineCalls._(this._t);
  final TechnasWhatsApp _t;

  /// Your app's numbers in the mode of your secret; in test mode, the pilot number too.
  Future<WhatsAppLines> list() async => WhatsAppLines.fromJson(await _t._call('GET', '/v1/whatsapp/lines'));
}

/// `whatsapp.flows`: the conversation flow each number answers with.
class WhatsAppFlows {
  WhatsAppFlows._(this._t);
  final TechnasWhatsApp _t;

  /// Checks a flow without storing it. A flow with defects completes with `valid: false`, never throws.
  Future<FlowValidation> validate(Map<String, dynamic> flow) async =>
      FlowValidation.fromJson(await _t._call('POST', '/v1/whatsapp/flows/validate', body: {'flow': flow}));

  /// The flow stored on this number (`configured: false` when there is none).
  Future<FlowState> get(String phoneNumberId) async =>
      FlowState.fromJson(await _t._call('GET', '/v1/whatsapp/lines/${_line(phoneNumberId)}/flow'));

  /// Stores [flow] on this number; it answers with it right away.
  ///
  /// [notUnderstood]: sent when the flow does not understand a message.
  /// Throws [InvalidFlowException] (read `defects`) for a refused flow, `line_taken` (409) for a number already in use.
  Future<FlowState> put(String phoneNumberId, Map<String, dynamic> flow, {String? notUnderstood}) async {
    final body = <String, dynamic>{'flow': flow, if (notUnderstood != null) 'not_understood': notUnderstood};
    return FlowState.fromJson(await _t._call('PUT', '/v1/whatsapp/lines/${_line(phoneNumberId)}/flow', body: body));
  }

  /// Removes the flow from this number. `not_found` (404) when nothing was stored.
  Future<FlowState> remove(String phoneNumberId) async =>
      FlowState.fromJson(await _t._call('DELETE', '/v1/whatsapp/lines/${_line(phoneNumberId)}/flow'));
}
