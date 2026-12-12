import 'package:flutter_test/flutter_test.dart';
import 'package:patchdeck/diff/syntax.dart';

List<(String, int)> tokens(String s, SyntaxLanguage l, [int state = 0]) {
  final r = tokenizeLine(s, l, state);
  final sp = r.spans;
  if (sp == null) return [];
  return [for (var i = 0; i < sp.length; i += 3) (s.substring(sp[i], sp[i + 1]), sp[i + 2])];
}

void main() {
  test('language detection', () {
    expect(languageForPath('a/b.tsx'), SyntaxLanguage.js);
    expect(languageForPath('x.MJS'), SyntaxLanguage.js);
    expect(languageForPath('s.scss'), SyntaxLanguage.css);
    expect(languageForPath('README.md'), isNull);
  });

  test('js tokens', () {
    final t = tokens('export const x: Foo = bar(1, "s"); // c', SyntaxLanguage.js);
    expect(t, contains(('export', TokenKind.keyword)));
    expect(t, contains(('Foo', TokenKind.type)));
    expect(t, contains(('bar', TokenKind.function)));
    expect(t, contains(('1', TokenKind.number)));
    expect(t, contains(('"s"', TokenKind.string)));
    expect(t.last, ('// c', TokenKind.comment));
  });

  test('block comment and template literal carry state', () {
    expect(tokenizeLine('a /* open', SyntaxLanguage.js, 0).state, 1);
    expect(tokenizeLine('still */ b', SyntaxLanguage.js, 1).state, 0);
    expect(tokenizeLine('x = `multi', SyntaxLanguage.js, 0).state, 2);
    expect(tokenizeLine('line`;', SyntaxLanguage.js, 2).state, 0);
    expect(tokenizeLine('y = `one`;', SyntaxLanguage.js, 0).state, 0);
  });

  test('css tokens', () {
    final t = tokens('  color: #fff !important; margin: 4px;', SyntaxLanguage.css);
    expect(t, contains(('color', TokenKind.property)));
    expect(t, contains(('#fff', TokenKind.number)));
    expect(t, contains(('!important', TokenKind.keyword)));
    expect(t, contains(('4px', TokenKind.number)));
  });

  test('php language detection', () {
    expect(languageForPath('app/Models/User.php'), SyntaxLanguage.php);
    expect(languageForPath('views/home.PHTML'), SyntaxLanguage.php);
  });

  test('php tokens', () {
    final t = tokens(r'<?php public function find(int $id): ?User { return $this->repo->get($id); } // c', SyntaxLanguage.php);
    expect(t, contains(('<?php', TokenKind.keyword)));
    expect(t, contains(('public', TokenKind.keyword)));
    expect(t, contains(('find', TokenKind.function)));
    expect(t, contains(('int', TokenKind.keyword)));
    expect(t, contains((r'$id', TokenKind.property)));
    expect(t, contains(('User', TokenKind.type)));
    expect(t, contains((r'$this', TokenKind.keyword)));
    expect(t, contains(('repo', TokenKind.property)));
    expect(t, contains(('get', TokenKind.function)));
    expect(t.last, ('// c', TokenKind.comment));
  });

  test('php keywords are case-insensitive, # comments, attributes', () {
    expect(tokens('IF (TRUE) {}', SyntaxLanguage.php), contains(('IF', TokenKind.keyword)));
    expect(tokens(r'$a = 1; # note', SyntaxLanguage.php).last, ('# note', TokenKind.comment));
    final attr = tokens("#[Route('/x')]", SyntaxLanguage.php);
    expect(attr, contains(('Route', TokenKind.function)));
    expect(attr, contains(("'/x'", TokenKind.string)));
  });

  test('php multi-line state', () {
    expect(tokenizeLine('/** doc', SyntaxLanguage.php, 0).state, 1);
    expect(tokenizeLine(' */ x', SyntaxLanguage.php, 1).state, 0);
    expect(tokenizeLine(r'$s = "multi', SyntaxLanguage.php, 0).state, 3);
    expect(tokenizeLine('line";', SyntaxLanguage.php, 3).state, 0);
    expect(tokenizeLine(r"$s = 'multi", SyntaxLanguage.php, 0).state, 4);

    final h = tokenizeLine(r'$sql = <<<SQL', SyntaxLanguage.php, 0).state;
    expect(h, greaterThan(4));
    expect(tokenizeLine('SELECT * FROM t', SyntaxLanguage.php, h).state, h);
    expect(tokenizeLine('  SQLX', SyntaxLanguage.php, h).state, h);
    final close = tokens('    SQL;', SyntaxLanguage.php, h);
    expect(close, [('    SQL', TokenKind.string)]);
    expect(tokenizeLine('    SQL;', SyntaxLanguage.php, h).state, 0);
    expect(tokenizeLine("<<<'EOT'", SyntaxLanguage.php, 0).state, greaterThan(4));
  });
}
