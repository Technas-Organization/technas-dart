# technas (Dart) : règles pour un agent de code

Consignes pour un assistant de code. Appliquez-les dans l'application de l'utilisateur, pas dans ce dépôt.

Un seul client, un seul secret, deux produits : les paiements (`pay`) et les comptes des utilisateurs (`accounts`). **Ce paquet n'a ni les parcours WhatsApp, ni l'IA, ni la voix** : aujourd'hui ils existent dans les SDK [Node](https://github.com/Technas-Organization/technas-node) et [Python](https://github.com/Technas-Organization/technas-python). Ne les inventez pas ici : dites-le à l'utilisateur. Les appels téléphoniques ne sont dans aucun SDK.

## Avant de commencer

1. Dart 3.3+, **côté serveur seulement** (shelf, Dart Frog, un outil en ligne de commande). **Jamais dans une app Flutter** : là, [`technas_flutter_auth`](https://github.com/Technas-Organization/technas-flutter-auth) pour la connexion et `package:technas_pay/app.dart` pour ouvrir la page de paiement, sans secret.
2. `TECHNAS_SECRET` doit exister dans l'environnement serveur ou dans `.env`, et commencer par `tps_test_`. S'il manque, demandez-le à l'utilisateur. **N'en inventez pas, ne l'affichez pas, ne le loggez pas, ne le commitez pas.** Vérifiez que `.env` est ignoré par git.
3. Installez : dans `pubspec.yaml`, `technas:` avec `git: { url: https://github.com/Technas-Organization/technas-dart.git, ref: v0.1.0 }`.

```dart
import 'package:technas/technas.dart';

final t = Technas();   // lit TECHNAS_SECRET
```

## Quel appel pour quoi

| Besoin | Appel |
|---|---|
| Faire payer une commande | `t.pay.payments.create(amount: 5000, reference: 'commande-42', customer: {'email': …, 'name': …}, returnUrl: …)` → `payment.checkoutUrl` |
| Savoir qu'elle est payée | `t.pay.webhooks.handle(rawBody, signature, WebhookHandlers(onCompleted: …))` sur la route d'avis ; `t.pay.webhooks.verify(rawBody, signature)` pour lire l'événement seul |
| Suivre un paiement, rattraper un avis manqué | `t.pay.payments.get(id)`, `t.pay.payments.getByReference(reference)`, `t.pay.payments.list(limit: 20)` |
| Annuler un essai, rembourser | `t.pay.payments.cancel(id)`, `t.pay.payments.refund(id, amount: ?)` ; `t.pay.refunds.get(id)` |
| Lire ou recharger le solde | `t.pay.balance.get()`, `t.pay.balance.topUp(amount: 20000, currency: 'XOF')` |
| Tout le reste des paiements (devis, réseaux, compte carte, reversements, tests) | `t.pay.client` : le client du paquet mince, par exemple `t.pay.client.simulateTestPayment(id, 'completed')` |
| Retrouver ou créer le compte d'un numéro ou d'un e-mail | `t.accounts.users.resolve(phone: '+22890123456', proof: Proof.verified)` |
| Vérifier le jeton d'un utilisateur | `t.accounts.tokens.verify(token)` |
| Lire les comptes, donner des rôles, bloquer, brancher la connexion | `t.accounts.users.get(id)`, `t.accounts.users.list(search: …)`, `t.accounts.users.setRoles(id, roles)`, `t.accounts.users.disable(id)`, `t.accounts.users.enable(id)`, `t.accounts.users.revokeSessions(id)`, `t.accounts.roles.declare(roles)`, `t.accounts.roles.list()`, `t.accounts.config()` |

Les règles détaillées de chaque produit, à lire avant d'écrire : paiements, [AGENTS.md de `technas_pay`](https://github.com/Technas-Organization/technas-pay-dart/blob/main/AGENTS.md) ; comptes, [AGENTS.md de `technas_accounts`](https://github.com/Technas-Organization/technas-accounts-dart/blob/main/AGENTS.md).

## Recettes : partir du besoin

| # | Besoin | En test | Demande Technas |
|---|---|---|---|
| 1 | Encaisser (mobile money, carte) | oui : page de test, paiement simulé | la production ouverte dans la Console (compte d'encaissement) |
| 2 | Connecter une personne par son numéro ou son e-mail | oui | la connexion ouverte pour l'app dans la Console (Utilisateurs › Connexion) |
| 3 | Parcours WhatsApp, IA, voix | **pas dans ce paquet** | SDK Node ou Python |
| 4 | Appels téléphoniques | **dans aucun SDK** | ne l'inventez pas : dites-le à l'utilisateur |

### 1. Encaisser

Créez le paiement côté serveur, envoyez la personne sur la page de paiement, et ne marquez la commande payée **que** dans `onCompleted` (avis signé `payment.completed`), jamais au retour du navigateur. `reference` est votre numéro de commande, unique par essai. `failed` n'est pas définitif : n'annulez rien, ne relancez rien avant `onExpired`.

```dart
import 'package:technas/technas.dart';

final t = Technas();

/// Rend l'adresse de la page de paiement d'une commande. Marquez-la payée dans onCompleted, pas ici.
Future<String?> payer(String reference, int montant, String email) async {
  final payment = await t.pay.payments.create(
    amount: montant,
    reference: reference,
    customer: {'email': email},
    returnUrl: 'https://boutique.exemple/merci',
  );
  return payment.checkoutUrl;
}
```

### 2. Connecter par numéro

`resolve` retrouve le compte d'un numéro ou d'un e-mail, ou le crée. La preuve `verified` se passe **seulement** si VOTRE app vient de vérifier ce numéro elle-même ; sinon c'est donner le compte d'un autre. Un jeton reçu d'une app se vérifie toujours par `tokens.verify` avant de croire ce qu'il contient.

### Automatiser un process d'entreprise

Avec ce paquet : identifier la personne (`accounts`), lui faire payer une commande ou une facture (`pay`), et faire avancer le dossier sur `onCompleted`. Le guichet WhatsApp et le jugement par l'IA demandent le SDK Node ou Python sur un autre service, ou un parcours configuré dans la Console.

## Erreurs

`TechnasPayException` pour les paiements, `TechnasException` pour les comptes : testez le `code`, jamais le message. Les codes et quoi faire sont dans les deux AGENTS.md ci-dessus. `accounts_not_enabled` : la connexion n'est pas ouverte dans la Console ; `invalid_api_key` : la clé est révoquée ou d'un autre environnement. Dans les deux cas, demandez à l'utilisateur, ne contournez pas.

## Passer en réel

Remplacez seulement le secret par `tps_live_…`. Un paiement réel déplace de l'argent, et bloquer un compte touche une vraie personne : **seulement avec l'accord explicite de l'utilisateur**, après un essai complet en test.
