// technas beautygo: every journey speaks to its own route with the right identity, and refuses
// a malformed call before anything leaves.
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:technas/technas.dart';
import 'package:test/test.dart';

const secret = 'tps_test_pk_demo12345678.whsec_demo';
const user = 'aaa.bbb.ccc';

(Beautygo, List<http.Request>) client([Map<String, Object?> routes = const {}]) {
  final seen = <http.Request>[];
  final mock = MockClient((request) async {
    seen.add(request);
    final answer = routes['${request.method} ${request.url.path}'];
    if (answer == null) return http.Response(jsonEncode({'code': 'not_found', 'message': 'Not found'}), 404);
    if (answer is (int, Object?)) return http.Response(answer.$2 == null ? '' : jsonEncode(answer.$2), answer.$1);
    return http.Response(jsonEncode(answer), 200);
  });
  return (Beautygo(secret: secret, httpClient: mock), seen);
}

Matcher refused([String code = 'invalid_request']) =>
    throwsA(isA<BeautygoException>().having((e) => e.code, 'code', code));

Object? body(http.Request request) => request.body.isEmpty ? null : jsonDecode(request.body);

String sign(String raw, int t, [String key = 'whsec_demo']) =>
    't=$t,s=${Hmac(sha256, utf8.encode(key)).convert(utf8.encode('$t.$raw'))}';

void main() {
  test('the secret is parsed and wanted', () {
    expect(Beautygo(secret: secret).testMode, isTrue);
    expect(Beautygo(secret: 'tps_live_a.b').testMode, isFalse);
    expect(() => Beautygo(secret: 'nope').testMode, refused('missing_secret'));
  });

  test('the module hangs on the one client and shares its secret', () async {
    final seen = <http.Request>[];
    final t = Technas(
        secret: secret,
        baseUrl: 'https://technas.test',
        httpClient: MockClient((r) async {
          seen.add(r);
          return http.Response(jsonEncode({'id': 'u1'}), 200);
        }));
    expect((await t.beautygo.asUser(user).me.get()).id, 'u1');
    expect('${seen.single.url}', 'https://technas.test/v1/beautygo/me');
    expect(seen.single.headers['Authorization'], 'Bearer pk_demo12345678');
  });

  test('asUser wants a token, every call carries it, a profile never claims more than said', () async {
    final (beautygo, seen) = client({
      'GET /v1/beautygo/me': {'id': 'u1', 'email': 'awa@example.com', 'created': true, 'role': 'admin', 'scope': 'all'},
    });
    for (final bad in ['', 'not a token', 'a.b']) {
      expect(() => beautygo.asUser(bad), refused());
    }
    final me = await beautygo.asUser(user).me.get();
    expect([me.id, me.email, me.created, me.role, me.scope], ['u1', 'awa@example.com', true, 'client', 'app']);
    expect(seen.single.headers['X-Technas-User-Token'], user);
  });

  test('update, and unlink removes the link only', () async {
    final (beautygo, seen) = client({
      'PATCH /v1/beautygo/me': {'id': 'u1', 'name': 'Awa'},
      'DELETE /v1/beautygo/me': (204, null),
    });
    final session = beautygo.asUser(user);
    await expectLater(session.me.update(), refused());
    expect((await session.me.update(name: 'Awa')).name, 'Awa');
    expect(body(seen[0]), {'name': 'Awa'});
    await session.me.unlink();
    expect(seen[1].method, 'DELETE');
    expect(body(seen[1]), isNull);
  });

  test('link by code', () async {
    final (beautygo, seen) = client({
      'POST /v1/beautygo/link': (202, {'sent': true, 'channel': 'email'}),
      'POST /v1/beautygo/link/confirm': {'id': 'u9', 'role': 'provider', 'scope': 'account'},
    });
    final session = beautygo.asUser(user);
    expect(await session.link.request(), (sent: true, channel: 'email'));
    for (final bad in ['', '12345', '1234567', '12a456', '123456\n']) {
      await expectLater(session.link.confirm(bad), refused());
    }
    expect(seen.length, 1);
    final me = await session.link.confirm('123456');
    expect([me.role, me.scope], ['provider', 'account']);
    expect(body(seen[1]), {'code': '123456'});
  });

  test('booking: the contract, one idempotency key per attempt, nothing leaves when malformed', () async {
    final (beautygo, seen) = client({
      'POST /v1/beautygo/bookings': (201, {'id': 'bk_1'}),
      'GET /v1/beautygo/bookings': {'bookings': []},
      'GET /v1/beautygo/bookings/b1': {'id': 'b1'},
      'POST /v1/beautygo/bookings/b1/cancel': {'id': 'b1'},
      'POST /v1/beautygo/bookings/b1/reschedule': {'id': 'b1'},
      'POST /v1/beautygo/bookings/b1/deposit': {'checkout_url': 'https://pay.example/x'},
    });
    final b = beautygo.asUser(user).bookings;
    const at = '2027-01-12T10:00:00+01:00';
    await expectLater(b.create(providerId: 'a/b', serviceId: 's1', startAt: at), refused());
    await expectLater(b.create(providerId: 'p1', serviceId: 's1', startAt: '2027-01-12T10:00:00'), refused());
    await expectLater(b.create(providerId: 'p1', serviceId: 's1', startAt: DateTime(2027)), refused());
    await expectLater(b.create(providerId: 'p1', serviceId: 's1', startAt: at, venue: 'moon'), refused());
    await expectLater(b.create(providerId: 'p1', serviceId: 's1', startAt: at, notes: 'x' * 1001), refused());
    await expectLater(b.list(status: 'soon'), refused());
    await expectLater(b.list(limit: 51), refused());
    await expectLater(b.get('../x'), refused());
    await expectLater(b.reschedule('b1', startAt: '2027-01-12'), refused());
    await expectLater(b.payDeposit('b1', returnUrl: 'http://site.example'), refused());
    await expectLater(b.payDeposit('b1', returnUrl: 'https://site.example', cancelUrl: 'javascript:x'), refused());
    await expectLater(b.payDeposit('b1', returnUrl: 'https://site.example', rail: 'cash'), refused());
    expect(seen, isEmpty);

    await b.create(providerId: 'p1', serviceId: 's1', startAt: at, venue: 'home');
    await b.create(providerId: 'p1', serviceId: 's1', startAt: at, idempotencyKey: 'fixe-1');
    expect(body(seen[0]), {'provider_id': 'p1', 'service_id': 's1', 'start_at': at, 'venue': 'home'});
    expect(seen[0].headers['Idempotency-Key'], hasLength(32));
    expect(seen[1].headers['Idempotency-Key'], 'fixe-1');
    await b.list(status: 'upcoming', limit: 10);
    await b.get('b1');
    await b.cancel('b1', reason: 'malade');
    await b.reschedule('b1', startAt: DateTime.utc(2027, 1, 13, 9));
    await b.payDeposit('b1', returnUrl: 'https://site.example/merci', rail: 'card');
    expect(seen[2].url.queryParameters, {'status': 'upcoming', 'limit': '10'});
    expect(body(seen[4]), {'reason': 'malade'});
    expect(body(seen[5]), {'start_at': '2027-01-13T09:00:00.000Z'});
    expect(body(seen[6]), {'return_url': 'https://site.example/merci', 'rail': 'card'});
    expect(seen.skip(3).map((r) => r.url.path), [
      '/v1/beautygo/bookings/b1', '/v1/beautygo/bookings/b1/cancel',
      '/v1/beautygo/bookings/b1/reschedule', '/v1/beautygo/bookings/b1/deposit',
    ]);
  });

  test('api: a catalogue route goes out under /api, with the token, the query and the body', () async {
    final (beautygo, seen) = client({
      'GET /v1/beautygo/api/bookings/stylist/me': {'bookings': []},
      'PUT /v1/beautygo/api/users/profile': {'ok': true},
    });
    final api = beautygo.asUser(user).api;
    expect(await api.get('/bookings/stylist/me', query: {'status': 'confirmed'}), {'bookings': []});
    expect(seen[0].url.queryParameters, {'status': 'confirmed'});
    expect(seen[0].headers['X-Technas-User-Token'], user);
    await api.request('put', '/users/profile/', body: {'bio': 'Bonjour'});
    expect(seen[1].url.path, '/v1/beautygo/api/users/profile');
    expect(body(seen[1]), {'bio': 'Bonjour'});
  });

  test('api: nothing leaves outside the catalogue, for a twisted path or a wrong body', () async {
    final (beautygo, seen) = client();
    final api = beautygo.asUser(user).api;
    for (final (method, path) in [
      ('GET', '/admin/users'), ('POST', '/users/fcm-token'), ('POST', '/payments/checkout-boost'),
      ('POST', '/subscriptions/checkout-stripe'), ('GET', '/internal/users/u1/authz'), ('POST', '/ai-chat'),
      ('GET', '/bookings/../admin/users'), ('GET', '/bookings//stylist/me'), ('GET', '/bookings/%2e%2e/admin'),
      ('GET', '/users/a%2Fb/addresses'), ('GET', 'bookings'), ('GET', '/bookings?x=1'), ('GET', '/bookings#x'),
      ('TRACE', '/bookings'),
    ]) {
      await expectLater(api.request(method, path), refused(), reason: '$method $path');
    }
    await expectLater(api.request('GET', '/bookings', body: {'a': 1}), refused());
    await expectLater(api.request('POST', '/bookings', body: 'text'), refused());
    expect(seen, isEmpty);
  });

  test('routeFor: literal first, one segment per parameter, several for {x+}', () {
    expect(beautygoRouteFor('GET', '/bookings/stylist/me'), '/bookings/stylist/me');
    expect(beautygoRouteFor('get', '/bookings/stylist/me/'), '/bookings/stylist/me');
    expect(beautygoRouteFor('GET', '/bookings/search'), '/bookings/search');
    expect(beautygoRouteFor('POST', '/users/u1/block'), '/users/{user_id}/block');
    expect(beautygoRouteFor('POST', '/users/u1/u2/block'), isNull);
    expect(beautygoRouteFor('GET', '/media/public-url/a/b/c.jpg'), '/media/public-url/{object_key+}');
    expect(beautygoRouteFor('DELETE', '/bookings/stylist/me'), isNull);
  });

  test('the catalogue is the one of the JavaScript module', () {
    final closed = RegExp(r'(^|/)(admin|internal)(/|$)|webhook|callback|fcm-token|^/auth(/|$)|connexion-web|verify-apple'
        r'|verify-google|linked-accounts|entitlements|^/ai(/|$)|ecran');
    expect(beautygoRoutes.where((r) => closed.hasMatch(r.$1)), isEmpty);
    final money = RegExp(r'^/(payments|subscriptions|stripe-connect|wallet|gifts|gift-cards|gift-pots|shop|streak|boosts'
        r'|referrals|campaigns|delegations|config)(/|$)');
    expect(beautygoRoutes.where((r) => money.hasMatch(r.$1) && r.$2 != 'GET'), isEmpty);
    expect(beautygoRoutes.length, 618);
    expect(beautygoRoutes.fold<int>(0, (n, r) => n + r.$2.split(' ').length), 711);
  });

  test('server refusals keep their code; a dead network or a 5xx says unavailable', () async {
    final (beautygo, _) = client({
      'GET /v1/beautygo/me': (403, {'code': 'consent_required', 'message': 'Ask for the code'}),
    });
    await expectLater(beautygo.asUser(user).me.get(),
        throwsA(isA<BeautygoException>().having((e) => '${e.code} ${e.status}', 'code', 'consent_required 403')));
    final down = Beautygo(secret: secret, httpClient: MockClient((_) async => throw http.ClientException('down')));
    await expectLater(down.asUser(user).me.get(), refused('unavailable'));
    final silent = Beautygo(secret: secret, httpClient: MockClient((_) async => http.Response('<html>', 502)));
    await expectLater(silent.asUser(user).me.get(), refused('unavailable'));
  });

  test('webhook: the signature on the raw body, in time, with the webhook part of the secret', () {
    const now = 1800000000;
    final beautygo = Beautygo(secret: secret, now: () => DateTime.fromMillisecondsSinceEpoch(now * 1000));
    final raw = jsonEncode({'id': 'evt_1', 'type': 'booking.created', 'created_at': '2027-01-01T00:00:00Z', 'data': {'booking_id': 'b1'}});
    final event = beautygo.verifyWebhook(raw, sign(raw, now));
    expect([event.id, event.type, event.createdAt, event.data], ['evt_1', 'booking.created', '2027-01-01T00:00:00Z', {'booking_id': 'b1'}]);
    for (final header in [
      null, '', 's=abc', sign(raw, now - 301), sign(raw, now + 301), sign('$raw ', now), sign(raw, now, 'autre'),
      '${sign(raw, now)}0',
    ]) {
      expect(() => beautygo.verifyWebhook(raw, header), refused('invalid_signature'), reason: '$header');
    }
    expect(() => beautygo.verifyWebhook('pas du json', sign('pas du json', now)), refused('invalid_signature'));
  });
}
