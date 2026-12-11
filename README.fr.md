# Technas pour Dart

Les paiements, les comptes de vos utilisateurs et les parcours WhatsApp derrière **un seul client et un seul secret**.
[Read in English](README.md).

```dart
import 'package:technas/technas.dart';

final t = Technas();                             // lit TECHNAS_SECRET

final payment = await t.pay.payments.create(
  amount: 5000, reference: 'commande-42',
  customer: {'email': 'awa@exemple.com', 'name': 'Awa Mensah'},
  returnUrl: 'https://boutique.exemple/merci',
);
print(payment.checkoutUrl);

final user = await t.accounts.users.resolve(phone: '+22890123456', proof: Proof.verified);
final check = await t.accounts.tokens.verify(jetonDAcces);
```

## Choisir son paquet

Comme une boîte à outils livrée en plusieurs variantes, Technas se prend à la carte. Le même
code, plusieurs découpes :

| Vous voulez | Installer |
|---|---|
| Tout | `technas` (ce paquet) : `import 'package:technas/technas.dart'` |
| Les paiements seuls | [`technas_pay`](https://github.com/Technas-Organization/technas-pay-dart) |
| Les comptes seuls | [`technas_accounts`](https://github.com/Technas-Organization/technas-accounts-dart) |

Le paquet complet dépend des paquets minces, jamais l'inverse : un paquet mince ne tire rien d'un
autre produit. Dans `technas`, le client d'un produit n'est créé qu'au moment où vous y touchez.

## Installer

```yaml
# pubspec.yaml
dependencies:
  technas:
    git:
      url: https://github.com/Technas-Organization/technas-dart.git
      ref: v0.1.0
```

Dart 3.3 ou plus. **Côté serveur seulement** : jamais de secret dans une app Flutter (là, prenez [`technas_flutter_auth`](https://github.com/Technas-Organization/technas-flutter-auth) pour la connexion et `package:technas_pay/app.dart` pour les paiements, en passant par votre serveur).

Votre secret vient de la [console](https://console.technas.fr) (**Développeurs › Clés**) :
`tps_test_…` pour le bac à sable (aucun argent réel, utilisateurs du bac à sable), `tps_live_…`
pour la production. Posez-le dans `TECHNAS_SECRET`.

## Ce qu'il y a dedans

| | |
|---|---|
| `t.pay.payments` | `create`, `get`, `getByReference`, `cancel`, `refund`, `list` |
| `t.pay.refunds` / `t.pay.balance` | `get` / `get`, `topUp` |
| `t.pay.webhooks` | `verify`, `handle` (webhooks signés) |
| `t.pay.client` | Tout le client mince `technas_pay`, pour le reste (numéro de reversement, compte carte, règles de devise…) |
| `t.accounts.users` | `resolve`, `get`, `list`, `setRoles`, `disable`, `enable`, `revokeSessions` |
| `t.accounts.roles` / `t.accounts.tokens` | `list`, `declare` / `verify` |
| `t.accounts.config()` | Ce que votre app branche pour connecter ses utilisateurs |
| `t.whatsapp.lines` / `t.whatsapp.flows` | `list` / `validate`, `get`, `put`, `remove` (parcours WhatsApp) |

Chaque produit garde sa documentation : [paiements](https://github.com/Technas-Organization/technas-pay-dart#readme),
[comptes](https://github.com/Technas-Organization/technas-accounts-dart/blob/main/README.fr.md). La référence complète de l'API est dans
la console (**Développeurs › Référence**).

## Parcours WhatsApp

Un parcours est la conversation qu'un numéro WhatsApp tient avec les personnes qui lui écrivent.
Il reste du JSON simple (`Map<String, dynamic>`, clés en français : `depart`, `mots`, `etapes`).
Actions : `texte`, `choix`, `media`, `lien`, `paiement`, `humain`, `modele`, et `ia` :
`{'type': 'ia'}` (avec, au choix, `'consigne': 'Réponds en deux phrases.'`, 500 signes au plus)
répond au dernier message texte de la personne à partir des informations données à l'IA dans la
console. Quand elle ne sait pas, elle passe la main à un humain. Une action `ia` ne va que dans une
étape qui attend un texte libre (jamais l'étape de départ).

```dart
final t = Technas();

// Accueil : questions fréquentes. Un menu, une réponse fixe, l'IA pour les questions libres,
// et le mot « menu » ramène au début depuis n'importe où.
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

final check = await t.whatsapp.flows.validate(flow);   // ne lève jamais pour un parcours fautif
if (!check.valid) throw StateError(check.defects.join('\n'));

final lines = await t.whatsapp.lines.list();
final pilot = lines.pilot!;                               // mode test : le numéro pilote partagé de Technas
await t.whatsapp.flows.put(pilot.phoneNumberId, flow, notUnderstood: 'Écrivez « menu » pour revenir au début.');
print('Sur WhatsApp, écrivez « test ${lines.pilotJoinCode} » au ${pilot.displayNumber}');
```

En mode test (`tps_test_…`), `lines.list()` rend aussi le numéro pilote de Technas (`pilot: true`),
partagé par toutes les apps : chacune y range son propre parcours. Un testeur arrive sur VOTRE
parcours pendant 24 h en lui écrivant `test <join_code>` (`lines.pilotJoinCode`). Avec un secret
`tps_live_…`, vous ne voyez que vos numéros.

| `code` d'erreur | Quand |
|---|---|
| `invalid_flow` (422) | Parcours refusé : attrapez `InvalidFlowException` et lisez `defects` |
| `not_found` (404) | Numéro hors de votre app, rien de rangé (`remove`), ou `phoneNumberId` qui n'a pas 5 à 30 chiffres (refusé avant tout appel, `status` 0) |
| `line_taken` (409) | Le numéro sert déjà ailleurs |
| `too_large` (413) | Parcours de plus de 192 Ko |
| `rate_limited` (429), `unavailable` (503) | `retryable` vaut true |

## Tests

```yaml
dart pub get
dart test
```

Licence MIT.
