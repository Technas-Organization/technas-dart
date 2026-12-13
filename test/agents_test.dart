// AGENTS.md et llms.txt suivent le code : ce sont les fichiers que lisent les agents de code des clients.
// Un appel public ajouté à ce paquet ou au paquet des comptes et oublié dans AGENTS.md échoue ici.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

String block(String source, String className) {
  final start = source.indexOf('\nclass $className {');
  return source.substring(start, source.indexOf('\n}\n', start));
}

/// Les appels publics, lus dans les sources : `t.pay.payments.create(`, `t.accounts.users.setRoles(`.
List<String> calls() {
  final found = <String>['t.accounts.config(', 't.pay.client'];
  final own = File('lib/technas.dart').readAsStringSync();
  for (final e in {'payments': 'Payments', 'refunds': 'Refunds', 'balance': 'BalanceCalls', 'webhooks': 'Webhooks'}.entries) {
    for (final m in RegExp(r'^  late final (\w+) = _c\.', multiLine: true).allMatches(block(own, e.value))) {
      found.add('t.pay.${e.key}.${m.group(1)}(');
    }
  }
  final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map<String, dynamic>;
  final package = (config['packages'] as List).firstWhere((p) => (p as Map)['name'] == 'technas_accounts') as Map;
  final root = Uri.parse(package['rootUri'] as String);
  final dir =
      root.isAbsolute ? root.toFilePath() : File('.dart_tool/package_config.json').absolute.parent.uri.resolveUri(root).toFilePath();
  final accounts = File('$dir/lib/technas_accounts.dart').readAsStringSync();
  for (final group in ['Users', 'Roles', 'Tokens']) {
    for (final m in RegExp(r'^  Future<.+?> ([a-z]\w*)\(', multiLine: true).allMatches(block(accounts, group))) {
      found.add('t.accounts.${group.toLowerCase()}.${m.group(1)}(');
    }
  }
  return found;
}

void main() {
  test('the guard sees the public calls', () {
    expect(calls(),
        containsAll(['t.pay.payments.create(', 't.pay.webhooks.handle(', 't.accounts.users.setRoles(', 't.accounts.tokens.verify(']));
    expect(calls().length, greaterThanOrEqualTo(23));
  });

  for (final file in ['AGENTS.md', 'llms.txt']) {
    test('$file: every public call, the version, and what is not in the package', () {
      final text = File(file).readAsStringSync();
      final version = RegExp(r'^version: (\S+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
      expect(calls().where((call) => !text.contains(call)).toList(), isEmpty);
      expect(text, contains('ref: v$version'));
      expect(text, allOf(contains('WhatsApp'), contains('appels téléphoniques')));
    });
  }

  test('AGENTS.md: four needs, and paid only on the signed notice', () {
    final text = File('AGENTS.md').readAsStringSync();
    expect(RegExp(r'^\| [1-4] \|', multiLine: true).allMatches(text).length, 4);
    expect(text, contains('payment.completed'));
  });
}
