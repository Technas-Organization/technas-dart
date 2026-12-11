# Technas for Dart

Payments, user accounts and WhatsApp flows behind **one client and one secret**. [Lire en français](README.fr.md).

```dart
import 'package:technas/technas.dart';

final t = Technas();                             // reads TECHNAS_SECRET

final payment = await t.pay.payments.create(
  amount: 5000, reference: 'order-42',
  customer: {'email': 'awa@example.com', 'name': 'Awa Mensah'},
  returnUrl: 'https://shop.example/thanks',
);
print(payment.checkoutUrl);

final user = await t.accounts.users.resolve(phone: '+22890123456', proof: Proof.verified);
final check = await t.accounts.tokens.verify(accessToken);
```

## Pick your package

Like a toolkit that ships in several builds, Technas comes in variants. Same code, different cuts:

| You want | Install |
|---|---|
| Everything | `technas` (this package): `import 'package:technas/technas.dart'` |
| Payments only | [`technas_pay`](https://github.com/Technas-Organization/technas-pay-dart) |
| User accounts only | [`technas_accounts`](https://github.com/Technas-Organization/technas-accounts-dart) |

The full package depends on the thin ones, never the reverse: a thin package pulls in nothing from
another product. Inside `technas`, a product client is created the first time you touch it.

## Install

```yaml
# pubspec.yaml
dependencies:
  technas:
    git:
      url: https://github.com/Technas-Organization/technas-dart.git
      ref: v0.1.0
```

Dart 3.3+. **Server side only**: never ship a secret in a Flutter app (there, use [`technas_flutter_auth`](https://github.com/Technas-Organization/technas-flutter-auth) for sign-in and `package:technas_pay/app.dart` for payments, through your backend).

Your secret comes from the [console](https://console.technas.fr) (**Developers › Keys**):
`tps_test_…` for the sandbox (no real money, sandbox users), `tps_live_…` for production. Put it
in `TECHNAS_SECRET`.

## What is inside

| | |
|---|---|
| `t.pay.payments` | `create`, `get`, `getByReference`, `cancel`, `refund`, `list` |
| `t.pay.refunds` / `t.pay.balance` | `get` / `get`, `topUp` |
| `t.pay.webhooks` | `verify`, `handle` (signed webhooks) |
| `t.pay.client` | The whole thin `technas_pay` client, for everything else (payout destination, card account, currency rules…) |
| `t.accounts.users` | `resolve`, `get`, `list`, `setRoles`, `disable`, `enable`, `revokeSessions` |
| `t.accounts.roles` / `t.accounts.tokens` | `list`, `declare` / `verify` |
| `t.accounts.config()` | What your app plugs in to sign users in |
| `t.whatsapp.lines` / `t.whatsapp.flows` | `list` / `validate`, `get`, `put`, `remove` (WhatsApp conversation flows) |

Each product keeps its own documentation: [payments](https://github.com/Technas-Organization/technas-pay-dart#readme),
[accounts](https://github.com/Technas-Organization/technas-accounts-dart#readme). The full API reference lives in the console
(**Developers › Reference**).

## WhatsApp flows

A flow is the conversation a WhatsApp number holds with the people who write to it. It stays
plain JSON (`Map<String, dynamic>`, French keys: `depart`, `mots`, `etapes`). Actions: `texte`,
`choix`, `media`, `lien`, `paiement`, `humain`, `modele`, and `ia`: `{'type': 'ia'}` (optionally
`'consigne': 'Réponds en deux phrases.'`, 500 characters at most) answers the person's last text
message from the information you gave the AI in the console. When it does not know, it hands over
to a human. An `ia` action only fits a step that waits for free text (never the first step).

```dart
final t = Technas();

// Welcome: frequent questions. A menu, a fixed answer, the AI for free questions,
// and the word "menu" brings people back to the start from anywhere.
final flow = <String, dynamic>{
  'depart': 'accueil',
  'mots': {'menu': 'accueil'},
  'etapes': {
    'accueil': {
      'actions': [
        {
          'type': 'choix',
          'texte': 'Bonjour {prenom} ! Que voulez-vous ?',
          'choix': [
            {'id': 'horaires', 'titre': 'Nos horaires'},
            {'id': 'question', 'titre': 'Une autre question'},
          ],
        },
      ],
      'suite': {'horaires': 'horaires', 'question': 'poser', '*': 'reponse_ia'},
    },
    'horaires': {
      'actions': [
        {'type': 'texte', 'texte': 'Lun-sam, 8 h - 19 h.'},
      ],
      'puis': 'accueil',
    },
    'poser': {
      'actions': [
        {'type': 'texte', 'texte': 'Posez votre question.'},
      ],
      'suite': {'*': 'reponse_ia'},
    },
    'reponse_ia': {
      'actions': [
        {'type': 'ia'},
      ],
      'suite': {'*': 'reponse_ia'},
    },
  },
};

final check = await t.whatsapp.flows.validate(flow);   // never throws for a bad flow
if (!check.valid) throw StateError(check.defects.join('\n'));

final lines = await t.whatsapp.lines.list();
final pilot = lines.pilot!;                               // test mode: the shared Technas pilot number
await t.whatsapp.flows.put(pilot.phoneNumberId, flow, notUnderstood: 'Écrivez « menu » pour revenir au début.');
print('On WhatsApp, write "test ${lines.pilotJoinCode}" to ${pilot.displayNumber}');
```

In test mode (`tps_test_…`), `lines.list()` also returns the Technas pilot number (`pilot: true`),
shared by every app: each app keeps its own flow there. A tester reaches YOUR flow for 24 h by
writing `test <join_code>` to it (`lines.pilotJoinCode`). With a `tps_live_…` secret you see your
own numbers only.

| Error `code` | When |
|---|---|
| `invalid_flow` (422) | Refused flow: catch `InvalidFlowException` and read `defects` |
| `not_found` (404) | Number outside your app, nothing stored (`remove`), or a `phoneNumberId` that is not 5 to 30 digits (refused before any call, `status` 0) |
| `line_taken` (409) | The number is already used elsewhere |
| `too_large` (413) | Flow over 192 KB |
| `rate_limited` (429), `unavailable` (503) | `retryable` is true |

## Tests

```yaml
dart pub get
dart test
```

MIT licence.
