import 'dart:typed_data';

/// Minimal, allocation-light tokenizers. Not a full grammar: the goal is
/// readable diffs at zero perceptible cost, computed once in the parse isolate.
enum SyntaxLanguage { js, css, php }

abstract final class TokenKind {
  static const keyword = 1;
  static const string = 2;
  static const comment = 3;
  static const number = 4;
  static const function = 5;
  static const type = 6;
  static const property = 7;
  static const punctuation = 8;
}

SyntaxLanguage? languageForPath(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0) return null;
  switch (path.substring(dot + 1).toLowerCase()) {
    case 'js' || 'jsx' || 'mjs' || 'cjs' || 'ts' || 'tsx' || 'mts' || 'cts':
      return SyntaxLanguage.js;
    case 'css' || 'scss' || 'less':
      return SyntaxLanguage.css;
    case 'php' || 'phtml' || 'php3' || 'php4' || 'php5' || 'php7' || 'php8' || 'phps':
      return SyntaxLanguage.php;
  }
  return null;
}

class TokenizeResult {
  const TokenizeResult(this.spans, this.state);
  final Int32List? spans;

  /// 0 = normal, 1 = inside block comment, 2 = inside template literal,
  /// 3 / 4 = inside a multi-line double / single quoted string (PHP),
  /// >= [_heredocBase] = inside a PHP heredoc / nowdoc (low bits hash the
  /// closing label).
  final int state;
}

const _jsKeywords = {
  'abstract',
  'any',
  'as',
  'async',
  'await',
  'boolean',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'constructor',
  'continue',
  'debugger',
  'declare',
  'default',
  'delete',
  'do',
  'else',
  'enum',
  'export',
  'extends',
  'false',
  'finally',
  'for',
  'from',
  'function',
  'get',
  'if',
  'implements',
  'import',
  'in',
  'infer',
  'instanceof',
  'interface',
  'is',
  'keyof',
  'let',
  'module',
  'namespace',
  'never',
  'new',
  'null',
  'number',
  'object',
  'of',
  'override',
  'private',
  'protected',
  'public',
  'readonly',
  'return',
  'satisfies',
  'set',
  'static',
  'string',
  'super',
  'switch',
  'symbol',
  'this',
  'throw',
  'true',
  'try',
  'type',
  'typeof',
  'undefined',
  'unique',
  'unknown',
  'var',
  'void',
  'while',
  'with',
  'yield',
};

TokenizeResult tokenizeLine(String s, SyntaxLanguage lang, int state) => switch (lang) {
  SyntaxLanguage.js => _tokenizeJs(s, state),
  SyntaxLanguage.css => _tokenizeCss(s, state),
  SyntaxLanguage.php => _tokenizePhp(s, state),
};

bool _isIdentStart(int c) => (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36 || c > 127;
bool _isIdent(int c) => _isIdentStart(c) || (c >= 48 && c <= 57);
bool _isDigit(int c) => c >= 48 && c <= 57;

TokenizeResult _tokenizeJs(String s, int state) {
  final out = <int>[];
  final n = s.length;
  var i = 0;

  void emit(int a, int b, int k) {
    if (b > a) {
      out
        ..add(a)
        ..add(b)
        ..add(k);
    }
  }

  if (state == 1) {
    final end = s.indexOf('*/');
    if (end < 0) {
      emit(0, n, TokenKind.comment);
      return TokenizeResult(_pack(out), 1);
    }
    emit(0, end + 2, TokenKind.comment);
    i = end + 2;
    state = 0;
  } else if (state == 2) {
    final (end, closed) = _scan(s, 0, 96);
    emit(0, end, TokenKind.string);
    if (!closed) return TokenizeResult(_pack(out), 2);
    i = end;
    state = 0;
  }

  while (i < n) {
    final c = s.codeUnitAt(i);
    if (c == 47 && i + 1 < n) {
      final d = s.codeUnitAt(i + 1);
      if (d == 47) {
        emit(i, n, TokenKind.comment);
        break;
      }
      if (d == 42) {
        final end = s.indexOf('*/', i + 2);
        if (end < 0) {
          emit(i, n, TokenKind.comment);
          return TokenizeResult(_pack(out), 1);
        }
        emit(i, end + 2, TokenKind.comment);
        i = end + 2;
        continue;
      }
    }
    if (c == 34 || c == 39) {
      final end = _scan(s, i + 1, c).$1;
      emit(i, end, TokenKind.string);
      i = end;
      continue;
    }
    if (c == 96) {
      final (end, closed) = _scan(s, i + 1, 96);
      emit(i, end, TokenKind.string);
      if (!closed) return TokenizeResult(_pack(out), 2);
      i = end;
      continue;
    }
    if (_isDigit(c) || (c == 46 && i + 1 < n && _isDigit(s.codeUnitAt(i + 1)))) {
      if (i > 0 && _isIdent(s.codeUnitAt(i - 1))) {
        i++;
        continue;
      }
      var j = i + 1;
      while (j < n && (_isIdent(s.codeUnitAt(j)) || s.codeUnitAt(j) == 46)) {
        j++;
      }
      emit(i, j, TokenKind.number);
      i = j;
      continue;
    }
    if (_isIdentStart(c)) {
      var j = i + 1;
      while (j < n && _isIdent(s.codeUnitAt(j))) {
        j++;
      }
      final word = s.substring(i, j);
      final prevDot = i > 0 && s.codeUnitAt(i - 1) == 46;
      if (!prevDot && _jsKeywords.contains(word)) {
        emit(i, j, TokenKind.keyword);
      } else {
        var k = j;
        while (k < n && s.codeUnitAt(k) == 32) {
          k++;
        }
        if (k < n && (s.codeUnitAt(k) == 40 || (s.codeUnitAt(k) == 60 && c >= 97))) {
          emit(i, j, TokenKind.function);
        } else if (c >= 65 && c <= 90) {
          emit(i, j, TokenKind.type);
        }
      }
      i = j;
      continue;
    }
    i++;
  }
  return TokenizeResult(_pack(out), 0);
}

TokenizeResult _tokenizeCss(String s, int state) {
  final out = <int>[];
  final n = s.length;
  var i = 0;

  void emit(int a, int b, int k) {
    if (b > a) {
      out
        ..add(a)
        ..add(b)
        ..add(k);
    }
  }

  if (state == 1) {
    final end = s.indexOf('*/');
    if (end < 0) {
      emit(0, n, TokenKind.comment);
      return TokenizeResult(_pack(out), 1);
    }
    emit(0, end + 2, TokenKind.comment);
    i = end + 2;
  }
  final hasBrace = s.contains('{');

  while (i < n) {
    final c = s.codeUnitAt(i);
    if (c == 47 && i + 1 < n && s.codeUnitAt(i + 1) == 42) {
      final end = s.indexOf('*/', i + 2);
      if (end < 0) {
        emit(i, n, TokenKind.comment);
        return TokenizeResult(_pack(out), 1);
      }
      emit(i, end + 2, TokenKind.comment);
      i = end + 2;
      continue;
    }
    if (c == 47 && i + 1 < n && s.codeUnitAt(i + 1) == 47) {
      emit(i, n, TokenKind.comment); // scss / less line comments
      break;
    }
    if (c == 34 || c == 39) {
      final end = _scan(s, i + 1, c).$1;
      emit(i, end, TokenKind.string);
      i = end;
      continue;
    }
    if (c == 64 || c == 33) {
      // @media, !important
      var j = i + 1;
      while (j < n && (_isIdent(s.codeUnitAt(j)) || s.codeUnitAt(j) == 45)) {
        j++;
      }
      emit(i, j, TokenKind.keyword);
      i = j;
      continue;
    }
    if (c == 35 && !hasBrace) {
      var j = i + 1;
      while (j < n && _isIdent(s.codeUnitAt(j))) {
        j++;
      }
      emit(i, j, TokenKind.number); // hex color
      i = j;
      continue;
    }
    if (_isDigit(c) || (c == 46 && i + 1 < n && _isDigit(s.codeUnitAt(i + 1)))) {
      if (i > 0 && (_isIdent(s.codeUnitAt(i - 1)) || s.codeUnitAt(i - 1) == 45)) {
        i++;
        continue;
      }
      var j = i + 1;
      while (j < n && (_isIdent(s.codeUnitAt(j)) || s.codeUnitAt(j) == 46 || s.codeUnitAt(j) == 37)) {
        j++;
      }
      emit(i, j, TokenKind.number);
      i = j;
      continue;
    }
    if (_isIdentStart(c) || c == 45) {
      var j = i + 1;
      while (j < n && (_isIdent(s.codeUnitAt(j)) || s.codeUnitAt(j) == 45)) {
        j++;
      }
      var k = j;
      while (k < n && s.codeUnitAt(k) == 32) {
        k++;
      }
      if (k < n && s.codeUnitAt(k) == 40) {
        emit(i, j, TokenKind.function);
      } else if (!hasBrace && k < n && s.codeUnitAt(k) == 58 && (k + 1 >= n || s.codeUnitAt(k + 1) != 58)) {
        emit(i, j, TokenKind.property);
      }
      i = j;
      continue;
    }
    i++;
  }
  return TokenizeResult(_pack(out), 0);
}

// PHP keywords are case-insensitive: stored lower-case and matched that way.
const _phpKeywords = {
  'abstract',
  'and',
  'array',
  'as',
  'bool',
  'break',
  'callable',
  'case',
  'catch',
  'class',
  'clone',
  'const',
  'continue',
  'declare',
  'default',
  'die',
  'do',
  'echo',
  'else',
  'elseif',
  'empty',
  'enddeclare',
  'endfor',
  'endforeach',
  'endif',
  'endswitch',
  'endwhile',
  'enum',
  'eval',
  'exit',
  'extends',
  'false',
  'final',
  'finally',
  'float',
  'fn',
  'for',
  'foreach',
  'function',
  'global',
  'goto',
  'if',
  'implements',
  'include',
  'include_once',
  'instanceof',
  'insteadof',
  'int',
  'interface',
  'isset',
  'iterable',
  'list',
  'match',
  'mixed',
  'namespace',
  'never',
  'new',
  'null',
  'object',
  'or',
  'parent',
  'print',
  'private',
  'protected',
  'public',
  'readonly',
  'require',
  'require_once',
  'return',
  'self',
  'static',
  'string',
  'switch',
  'throw',
  'trait',
  'true',
  'try',
  'unset',
  'use',
  'var',
  'void',
  'while',
  'xor',
  'yield',
};

const _heredocBase = 0x100;

/// Stable (isolate-independent) hash of a heredoc label, folded into the
/// tokenizer state so the closing line can be recognised.
int _labelState(String label) {
  var h = 0x811c9dc5;
  for (var i = 0; i < label.length; i++) {
    h = ((h ^ label.codeUnitAt(i)) * 0x01000193) & 0xFFFFFF;
  }
  return _heredocBase + h;
}

TokenizeResult _tokenizePhp(String s, int state) {
  final out = <int>[];
  final n = s.length;
  var i = 0;

  void emit(int a, int b, int k) {
    if (b > a) {
      out
        ..add(a)
        ..add(b)
        ..add(k);
    }
  }

  int skipSpaces(int k) {
    while (k < n && (s.codeUnitAt(k) == 32 || s.codeUnitAt(k) == 9)) {
      k++;
    }
    return k;
  }

  if (state == 1) {
    final end = s.indexOf('*/');
    if (end < 0) {
      emit(0, n, TokenKind.comment);
      return TokenizeResult(_pack(out), 1);
    }
    emit(0, end + 2, TokenKind.comment);
    i = end + 2;
  } else if (state == 3 || state == 4) {
    final (end, closed) = _scan(s, 0, state == 3 ? 34 : 39);
    emit(0, end, TokenKind.string);
    if (!closed) return TokenizeResult(_pack(out), state);
    i = end;
  } else if (state >= _heredocBase) {
    // The closing label may be indented (PHP 7.3+) and followed by code.
    final a = skipSpaces(0);
    var b = a;
    while (b < n && _isIdent(s.codeUnitAt(b))) {
      b++;
    }
    if (b > a && (b == n || !_isIdent(s.codeUnitAt(b))) && _labelState(s.substring(a, b)) == state) {
      emit(0, b, TokenKind.string);
      i = b;
    } else {
      emit(0, n, TokenKind.string);
      return TokenizeResult(_pack(out), state);
    }
  }

  while (i < n) {
    final c = s.codeUnitAt(i);
    // Comments: //, /* */, and # (but not #[ attributes).
    if (c == 47 && i + 1 < n) {
      final d = s.codeUnitAt(i + 1);
      if (d == 47) {
        emit(i, n, TokenKind.comment);
        break;
      }
      if (d == 42) {
        final end = s.indexOf('*/', i + 2);
        if (end < 0) {
          emit(i, n, TokenKind.comment);
          return TokenizeResult(_pack(out), 1);
        }
        emit(i, end + 2, TokenKind.comment);
        i = end + 2;
        continue;
      }
    }
    if (c == 35) {
      if (i + 1 < n && s.codeUnitAt(i + 1) == 91) {
        i += 2; // attribute: let the name inside colour as a type
        continue;
      }
      emit(i, n, TokenKind.comment);
      break;
    }
    // Open / close tags.
    if (c == 60 && s.startsWith('<?', i)) {
      var j = i + 2;
      if (s.startsWith('php', j) || s.startsWith('PHP', j)) {
        j += 3;
      } else if (j < n && s.codeUnitAt(j) == 61) {
        j++; // <?=
      }
      emit(i, j, TokenKind.keyword);
      i = j;
      continue;
    }
    if (c == 63 && i + 1 < n && s.codeUnitAt(i + 1) == 62) {
      emit(i, i + 2, TokenKind.keyword);
      i += 2;
      continue;
    }
    // Heredoc / nowdoc: <<<LABEL, <<<"LABEL", <<<'LABEL'.
    if (c == 60 && s.startsWith('<<<', i)) {
      var a = skipSpaces(i + 3);
      if (a < n && (s.codeUnitAt(a) == 34 || s.codeUnitAt(a) == 39)) a++;
      var b = a;
      while (b < n && _isIdent(s.codeUnitAt(b))) {
        b++;
      }
      if (b > a && _isIdentStart(s.codeUnitAt(a))) {
        emit(i, n, TokenKind.string);
        return TokenizeResult(_pack(out), _labelState(s.substring(a, b)));
      }
    }
    if (c == 34 || c == 39) {
      final (end, closed) = _scan(s, i + 1, c);
      emit(i, end, TokenKind.string);
      if (!closed) return TokenizeResult(_pack(out), c == 34 ? 3 : 4);
      i = end;
      continue;
    }
    // Variables: $name ($this reads as a keyword).
    if (c == 36 && i + 1 < n && _isIdentStart(s.codeUnitAt(i + 1))) {
      var j = i + 2;
      while (j < n && _isIdent(s.codeUnitAt(j))) {
        j++;
      }
      emit(i, j, s.substring(i + 1, j) == 'this' ? TokenKind.keyword : TokenKind.property);
      i = j;
      continue;
    }
    if (_isDigit(c) || (c == 46 && i + 1 < n && _isDigit(s.codeUnitAt(i + 1)))) {
      if (i > 0 && _isIdent(s.codeUnitAt(i - 1))) {
        i++;
        continue;
      }
      var j = i + 1;
      while (j < n && (_isIdent(s.codeUnitAt(j)) || s.codeUnitAt(j) == 46)) {
        j++;
      }
      emit(i, j, TokenKind.number);
      i = j;
      continue;
    }
    if (_isIdentStart(c) && c != 36) {
      var j = i + 1;
      while (j < n && _isIdent(s.codeUnitAt(j)) && s.codeUnitAt(j) != 36) {
        j++;
      }
      final k = skipSpaces(j);
      final call = k < n && s.codeUnitAt(k) == 40;
      final afterArrow = i >= 2 && s.codeUnitAt(i - 1) == 62 && s.codeUnitAt(i - 2) == 45;
      if (afterArrow) {
        emit(i, j, call ? TokenKind.function : TokenKind.property);
      } else if (_phpKeywords.contains(s.substring(i, j).toLowerCase())) {
        emit(i, j, TokenKind.keyword);
      } else if (call) {
        emit(i, j, TokenKind.function);
      } else if (c >= 65 && c <= 90) {
        emit(i, j, TokenKind.type);
      }
      i = j;
      continue;
    }
    i++;
  }
  return TokenizeResult(_pack(out), 0);
}

/// Returns the index just past the closing [quote] and whether it was found.
(int, bool) _scan(String s, int from, int quote) {
  var j = from;
  final n = s.length;
  while (j < n) {
    final ch = s.codeUnitAt(j);
    if (ch == 92) {
      j += 2;
      continue;
    }
    j++;
    if (ch == quote) return (j, true);
  }
  return (n, false);
}

Int32List? _pack(List<int> v) => v.isEmpty ? null : Int32List.fromList(v);
