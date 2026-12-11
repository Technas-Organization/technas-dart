// WhatsApp: exact routes and verbs, the key, the bodies, and the errors a flow can meet.
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:technas/technas.dart';
import 'package:test/test.dart';

const secret = 'tps_test_pk_demo12345678.whsec_demo';
const line = '109876543210';
const headers = {'content-type': 'application/json; charset=utf-8'};

final flow = <String, dynamic>{
  'depart': 'accueil',
  'mots': {'menu': 'accueil'},
  'etapes': {
    'accueil': {
      'actions': [
        {
          'type': 'choix',
          'texte': 'Bonjour !',
          'choix': [
            {'id': 'horaires', 'titre': 'Nos horaires'},
          ],
        },
      ],
      'suite': {'horaires': 'horaires', '*': 'reponse_ia'},
    },
    'horaires': {
      'actions': [
        {'type': 'texte', 'texte': 'Lun-sam, 8 h - 19 h.'},
      ],
      'puis': 'accueil',
    },
    'reponse_ia': {
      'actions': [
        {'type': 'ia'},
      ],
      'suite': {'*': 'reponse_ia'},
    },
  },
};

/// A fake Technas that answers [status] with [answer] and records every request.
({Technas t, List<http.Request> seen}) fake(Object answer, {int status = 200}) {
  final seen = <http.Request>[];
  final client = MockClient((request) async {
    seen.add(request);
    return http.Response(jsonEncode(answer), status, headers: headers);
  });
  return (t: Technas(secret: secret, httpClient: client), seen: seen);
}

Map<String, dynamic> bodyOf(http.Request r) => jsonDecode(r.body) as Map<String, dynamic>;

void main() {
  group('lines.list', () {
    test('GET /v1/whatsapp/lines with the key; pilot and join code read', () async {
      final f = fake({
        'lines': [
          {'phone_number_id': '12345', 'display_number': '+228 90 00 00 00', 'pilot': false},
          {'phone_number_id': '99999', 'display_number': '+33 7 00 00 00 00', 'pilot': true},
        ],
        'pilot_join_code': 'AB12CD',
      });
      final lines = await f.t.whatsapp.lines.list();
      expect(f.seen.single.method, 'GET');
      expect(f.seen.single.url.toString(), 'https://pay-api.technas.fr/v1/whatsapp/lines');
      expect(f.seen.single.headers['Authorization'], 'Bearer pk_demo12345678');
      expect(f.seen.single.body, isEmpty);
      expect([for (final l in lines.lines) l.phoneNumberId], ['12345', '99999']);
      expect(lines.lines.first.displayNumber, '+228 90 00 00 00');
      expect(lines.lines.first.pilot, isFalse);
      expect(lines.pilot?.phoneNumberId, '99999');
      expect(lines.pilotJoinCode, 'AB12CD');
    });

    test('live mode: no pilot, no join code', () async {
      final f = fake({'lines': <Object>[], 'pilot_join_code': null});
      final lines = await f.t.whatsapp.lines.list();
      expect(lines.lines, isEmpty);
      expect(lines.pilot, isNull);
      expect(lines.pilotJoinCode, isNull);
    });
  });

  group('flows', () {
    test('validate: POST /v1/whatsapp/flows/validate with {flow}; defects are a result, not an error', () async {
      final f = fake({
        'valid': false,
        'defects': ['etapes.accueil: une action ia attend un texte libre'],
      });
      final check = await f.t.whatsapp.flows.validate(flow);
      expect(f.seen.single.method, 'POST');
      expect(f.seen.single.url.path, '/v1/whatsapp/flows/validate');
      expect(f.seen.single.headers['Authorization'], 'Bearer pk_demo12345678');
      expect(f.seen.single.headers['Content-Type'], startsWith('application/json'));
      expect(bodyOf(f.seen.single), {'flow': flow});
      expect(check.valid, isFalse);
      expect(check.defects, ['etapes.accueil: une action ia attend un texte libre']);
    });

    test('validate: a valid flow', () async {
      final f = fake({'valid': true, 'defects': <String>[]});
      final check = await f.t.whatsapp.flows.validate(flow);
      expect(check.valid, isTrue);
      expect(check.defects, isEmpty);
    });

    test('get: GET /v1/whatsapp/lines/{id}/flow, flow and not_understood read', () async {
      final f = fake({'phone_number_id': line, 'configured': true, 'flow': flow, 'not_understood': 'Écrivez menu.'});
      final state = await f.t.whatsapp.flows.get(line);
      expect(f.seen.single.method, 'GET');
      expect(f.seen.single.url.path, '/v1/whatsapp/lines/$line/flow');
      expect(f.seen.single.headers['Authorization'], 'Bearer pk_demo12345678');
      expect(state.phoneNumberId, line);
      expect(state.configured, isTrue);
      expect(state.flow, flow);
      expect(state.notUnderstood, 'Écrivez menu.');
    });

    test('get: nothing stored', () async {
      final f = fake({'phone_number_id': line, 'configured': false});
      final state = await f.t.whatsapp.flows.get(line);
      expect(state.configured, isFalse);
      expect(state.flow, isNull);
      expect(state.notUnderstood, isNull);
    });

    test('put: PUT /v1/whatsapp/lines/{id}/flow with flow and not_understood', () async {
      final f = fake({'phone_number_id': line, 'configured': true});
      final state = await f.t.whatsapp.flows.put(line, flow, notUnderstood: 'Écrivez menu.');
      expect(f.seen.single.method, 'PUT');
      expect(f.seen.single.url.path, '/v1/whatsapp/lines/$line/flow');
      expect(f.seen.single.headers['Authorization'], 'Bearer pk_demo12345678');
      expect(bodyOf(f.seen.single), {'flow': flow, 'not_understood': 'Écrivez menu.'});
      expect(state.configured, isTrue);
    });

    test('put without notUnderstood sends no not_understood key', () async {
      final f = fake({'phone_number_id': line, 'configured': true});
      await f.t.whatsapp.flows.put(line, flow);
      expect(bodyOf(f.seen.single), {'flow': flow});
    });

    test('remove: DELETE /v1/whatsapp/lines/{id}/flow', () async {
      final f = fake({'phone_number_id': line, 'configured': false});
      final state = await f.t.whatsapp.flows.remove(line);
      expect(f.seen.single.method, 'DELETE');
      expect(f.seen.single.url.path, '/v1/whatsapp/lines/$line/flow');
      expect(f.seen.single.headers['Authorization'], 'Bearer pk_demo12345678');
      expect(f.seen.single.body, isEmpty);
      expect(state.configured, isFalse);
    });
  });

  group('errors', () {
    test('422 invalid_flow: InvalidFlowException with its defects', () async {
      final f = fake({
        'code': 'invalid_flow',
        'message': 'The flow has defects',
        'defects': ['depart: étape inconnue', 'etapes.poser.suite: cible manquante'],
      }, status: 422);
      await expectLater(
          f.t.whatsapp.flows.put(line, flow),
          throwsA(isA<InvalidFlowException>()
              .having((e) => e.code, 'code', 'invalid_flow')
              .having((e) => e.status, 'status', 422)
              .having((e) => e.defects, 'defects', ['depart: étape inconnue', 'etapes.poser.suite: cible manquante'])));
    });

    test('422 invalid_flow is still a TechnasException', () async {
      final f = fake({
        'code': 'invalid_flow',
        'message': 'x',
        'defects': ['a'],
      }, status: 422);
      await expectLater(f.t.whatsapp.flows.put(line, flow), throwsA(isA<TechnasException>()));
    });

    test('422 invalid_request: a plain TechnasException with its errors', () async {
      final f = fake({
        'code': 'invalid_request',
        'message': 'Bad body',
        'errors': [
          {'field': 'flow'},
        ],
      }, status: 422);
      await expectLater(
          f.t.whatsapp.flows.put(line, flow),
          throwsA(isA<TechnasException>()
              .having((e) => e is InvalidFlowException, 'is InvalidFlowException', isFalse)
              .having((e) => e.code, 'code', 'invalid_request')
              .having((e) => e.errors, 'errors', isNotEmpty)));
    });

    test('404 not_found', () async {
      final f = fake({'code': 'not_found', 'message': 'Not found'}, status: 404);
      await expectLater(f.t.whatsapp.flows.remove(line),
          throwsA(isA<TechnasException>().having((e) => e.code, 'code', 'not_found').having((e) => e.status, 'status', 404)));
    });

    test('409 line_taken', () async {
      final f = fake({'code': 'line_taken', 'message': 'Taken'}, status: 409);
      await expectLater(f.t.whatsapp.flows.put(line, flow),
          throwsA(isA<TechnasException>().having((e) => e.code, 'code', 'line_taken').having((e) => e.status, 'status', 409)));
    });

    test('503 unavailable is retryable', () async {
      final f = fake({'code': 'unavailable', 'message': 'Later'}, status: 503);
      await expectLater(f.t.whatsapp.lines.list(), throwsA(isA<TechnasException>().having((e) => e.retryable, 'retryable', isTrue)));
    });

    for (final bad in ['1234', '1' * 31, '12345a', '+22890000000', '../12345', '', ' 12345']) {
      test('phoneNumberId "$bad" is refused without any call', () async {
        final f = fake({'phone_number_id': bad, 'configured': true});
        final flows = f.t.whatsapp.flows;
        for (final call in <Future<Object> Function()>[
          () => flows.get(bad),
          () => flows.put(bad, flow),
          () => flows.remove(bad),
        ]) {
          await expectLater(
              call(), throwsA(isA<TechnasException>().having((e) => e.code, 'code', 'not_found').having((e) => e.status, 'status', 0)));
        }
        expect(f.seen, isEmpty);
      });
    }

    test('phoneNumberId of 5 and 30 digits are accepted', () async {
      final f = fake({'phone_number_id': '12345', 'configured': false});
      await f.t.whatsapp.flows.get('12345');
      await f.t.whatsapp.flows.get('1' * 30);
      expect([for (final r in f.seen) r.url.path], ['/v1/whatsapp/lines/12345/flow', '/v1/whatsapp/lines/${'1' * 30}/flow']);
    });
  });
}
