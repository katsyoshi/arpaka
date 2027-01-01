## [2.3.0]

- Added commands that name the frontend: `arpaka ruby generate FILE` for `parse.y`
  and `arpaka custom generate FILE` for grammars with Ruby actions.
- Added `arpaka generate --source-dir DIR`, which finds the frontend from the files
  in the source tree.
- Added `arpaka ruby check FILE`, `arpaka custom check FILE` and
  `arpaka check --source-dir DIR`. They report shift/reduce and reduce/reduce
  conflicts, rules without an Action, changes to the Ruby source and warnings of
  Lrama without generating a parser.
- Source trees of Ruby 3.3 and 3.4 are compared with the `parse.y` of these releases,
  no longer with that of the development revision.
- `arpaka generate --ruby-source`, `arpaka generate --parse-y` and
  `arpaka sample generate` still work and will be removed in Arpaka 3.0.
- Arpaka now requires Ruby 4.0.10 or later. Earlier releases of Ruby 4.0 have bugs in
  Ruby Box and in `parse.y` that were fixed since. Generated files still run on every
  Ruby 4.0.
- Generated files now have the permissions that the umask allows, and `--force`
  keeps those of the file it replaces. Generated files had the mode 0644 before.
- `--help` and `-h` now show the usage even when the source tree or other
  arguments are wrong, as in `arpaka check --source-dir missing --help`.
- Errors in a grammar are now reported with their position instead of a backtrace.
  `Lrama::Ruby.generate`, `Arpaka.generate` and the `compile` methods raise
  `Lrama::Ruby::Error` or its subclass `Arpaka::Error` for them.
- `Lrama::Ruby.generate` and the generation commands now raise an error for invalid
  Ruby in a grammar. They returned or wrote a parser that cannot be loaded.
- Fixed valid code that was rejected:
  - `def f ...` without parentheses, and a backslash before CRLF;
  - `[]` after a call, as in `f(x)[]`;
  - keywords and operators as symbols before a newline or a keyword, as in
    `f to: :case`, and symbols after an operator method, as in `a&.<< :b`;
  - modifiers after `alias :a :b`, and `undef` of setters and operators;
  - an array right after the parameters of an operator method, as in
    `def []=(k, v) [k, v] end`, and `def (a).b(*) -1 end`;
  - `def nil.a`, `"a"::B`, `:$1` and `{a!: 1}`;
  - the literals `0d10`, `0b1r`, `42ri`, `<<""` and `%\a\`;
  - `+1` in patterns;
  - the empty escape `"\u{}"`;
  - `/é/n` in a binary source, `x.*?a` and `é - 1` in a binary source;
  - heredocs in sources whose encoding is not UTF-8 or US-ASCII.
- Fixed a warning about a binary regexp match that the parser printed for some
  non-ASCII identifiers, as in `あ -1`.
- Fixed wrong ASTs:
  - after `/(?<name>x)/ =~ y` inside `#{...}`, `name -1` subtracts from the local
    variable also for non-ASCII names, `%r{...}` and `(?'name'...)`, and other
    regexps with named groups no longer declare a variable;
  - names that start with a non-ASCII upper or title case letter, such as `É`, are
    constants, and named captures such as `(?<あ>.)` are local variables;
  - `_1 -1` outside a block subtracts from `_1`;
  - a backslash before a non-ASCII character is not part of a regexp, as in `/\é/`;
  - `+2.abs` calls `abs` on `+2`, as `-2.abs` does on `-2`;
  - `((a, b)) = c` and `a, *b, (c, d) = e` keep the nested targets;
  - `yield[1]`, `yield::A`, `yield - 1` and other operators after `yield` do not
    start an argument, and neither does `super::A`;
  - `__LINE__` in a heredoc is the line of the source, not of the heredoc;
  - `%r+\++` keeps the backslash of an escaped delimiter with a meaning in regexps;
  - `<<~` treats tabs as eight columns, empties lines of only blanks, and does not
    count or change lines inside `#{...}`;
  - `"\C-\?"` is `"\x1F"`, not `"\x7F"`, and a backslash and a newline after `\C-` or
    `\M-` are a newline;
  - a heredoc with `<<-` or `<<~` also ends at a line with other white space than
    blanks and tabs before the identifier;
  - CRLF of the source is a newline in strings, symbols, regexps and heredocs;
  - the value of `3i` is `Complex(0, 3)`, not `Complex(0, 3.0)`;
  - `/a/se` uses the last encoding option;
  - strings and symbols in binary sources, escapes such as `"\xff"` in other
    encodings, and non-ASCII instance, class and global variables have the encoding
    that Ruby gives them.
- Fixed invalid numbers such as `1__0` and `1_` being accepted. Literals that mix
  incompatible encodings now raise `LexerError` instead of
  `Encoding::CompatibilityError`.
- Fixed numbers with an explicit decimal base and a leading zero. `0d010` was 8, and
  `0d09` was rejected.
- Fixed invalid code being accepted:
  - floats with a leading zero, such as `00.1` and `08.0`;
  - `it` and `_1` in the default values of a parameter list, as in `->(x = it) { x }`;
  - assignments to `_1` to `_9` and parameters with these names;
  - regexp options `e`, `s`, `u` and `n` that do not fit the pattern, as in `/é/e`,
    and `/` in a character class, as in `/[/]/`;
  - non-ASCII characters in a US-ASCII source, except in comments and after `__END__`;
  - `a.||` and `a.&&`;
  - class and module names that are not constants, as in `class foo`;
  - constants and instance, class and global variables as parameter names, as in
    `def f(A)` and `proc { |@a| }`, and labels such as `A:` and `a?:`;
  - repeated `\C-` or `\M-` as in `"\C-\C-a"`, control characters after them, and a
    newline in `\u{...}`;
  - repeated parameter names, as in `def f(x, x)`, unless they start with `_`;
  - methods named `_1` to `_9`;
  - `...`, `*`, `**` and `&` as arguments without such a parameter of the method, and
    `...` as a parameter of a lambda or after a rest parameter;
  - a block after a block argument, as in `f(&b) { }` and `f(...) { }`;
  - a heredoc that ends right after a line with a backslash at its end;
  - expressions that never have a value where Ruby needs one, as in `z = return`,
    `f((break))` and `if (return); end`;
  - block arguments of `yield`, `return`, `break` and `next`, as in `yield(&b)`;
  - `^x` in patterns without a local variable `x`;
  - blocks of `yield`, as in `yield 1 do end`;
  - unknown regexp options, as in `/a/z`, which now raise `LexerError`;
  - patterns that assign twice to a variable or repeat a key, as in `[a, a]` and
    `{a: 1, a: 2}`, and variables in alternative patterns, as in `a | b`;
  - keys of patterns that cannot be variables, as in `{A:}`, or are interpolated;
  - `&.` in the targets of a multiple assignment, as in `a&.b, c = 1, 2`;
  - assignments to constants in methods, as in `def f; A = 1; end`.
- Fixed invalid regexps such as `/(/` raising `RegexpError`. They now raise
  `ParseError` with the reason and the position of the literal.
- Parsers generated by `Lrama::Ruby` raise `ParseError` instead of `RangeError` for
  token IDs such as `2**100`.
- Fixed the Actions of a changed `parse.y`. With the development, 3.3 and 3.4
  profiles, rules with other numbers than in the recorded grammar got the Action
  of another rule. Rules without an Action are now reported by the generator.
- Fixed `KeyError` instead of `UnsupportedSyntax` for `$1 += 2` in frontends
  generated from Ruby 4.1.
- Generation no longer needs `tool/id2token.rb` and `defs/id.def`. A Ruby source
  tree now needs `parse.y`, `COPYING` and `BSDL`.
- Removed 23 unused tokens from frontends generated with `--parse-y`.

## [2.2.0]

- **Breaking:** `&nil` in parameters, as in `def m(&nil)`, is now a `Parameter` with
  `kind: :block_disabled` and no name. It was a block parameter named `nil`.
- **Breaking:** `begin; a; end while b` and `begin; a; end until b` are now
  `PostTestLoop` nodes instead of `Loop`, with the same `kind`, `condition` and
  `body`. They run the body once before checking the condition, but had the same
  AST as `while b; begin; a; end; end`. Other loops are still `Loop`. Code that
  handles `Loop` must also handle `PostTestLoop`.
- Added a source profile for the Ruby 4.1 grammar.
- Added a source profile for the grammar of the Ruby 4.0 releases, pinned to
  v4.0.10. The profile called Ruby 4.0 until now targets a development revision
  between 4.0 and 4.1: it accepts `def m(a,)` and `def m(&nil)`, which Ruby 4.0
  rejects, and generation from the `parse.y` of a 4.0 release failed.
- Frontends generated from the Ruby 4.1 grammar represent `f(a: 1)` with
  `KeywordArguments` and `f({a: 1})` with `HashLiteral`. Older profiles keep
  `HashLiteral` for both.
- Sped up the lexer of generated frontends. Identifiers, blanks, comments and
  literal bodies are read in runs, and operators are looked up by their first
  byte. ASTs, locations and errors are unchanged.
- Generated Ruby frontends no longer record every parser and lexer step, which
  took time and memory. Parsers from `Lrama::Ruby` still record `parse_trace`;
  set `record_trace = false` to turn it off.
- Fixed code with `{` or `do` that was rejected: braces after an argument in spaced
  parentheses, as in `a (b) { }`; a `do` block after another, as in
  `a b do end.c do end`; `do` in parentheses in the condition of a loop; and
  braces in the default values of lambda parameters.
- Fixed `__END__` on the first line, which raised `NoMethodError`, and code that
  was dropped after an `__END__` that is not alone on its line.
- Fixed a UTF-8 byte order mark at the start of a source, which became part of the
  first name and hid `__END__`, `=begin` and an encoding comment after it.
- Fixed `it` and `_1` where Ruby does not allow them, which is now a `ParseError`:
  with an explicit parameter list, even an empty one, as in `->() { it }` and
  `proc { |x| _1 }`; together in one block; and numbered parameters in nested
  blocks, as in `proc { _1; proc { _1 } }`.
- Fixed `it` being read as a method call when it is assigned later in the block, as
  in `-> { it; it = 1 }`.
- Fixed names such as `_10` being read as numbered parameters.
- Fixed symbols followed by `=>` without a space, as in `{:a=>1}`.
- Fixed a leading splat before keywords in an array and before `...`, as in
  `[*a, b: 1]` and `g(*a, ...)`.
- Fixed an empty `else` in `case` being dropped. `Case#else_body` is now `[]` for
  an empty `else` and `nil` without one, which makes `case/in` raise
  `NoMatchingPatternError`.

## [2.1.0]

- Added `parse_with_locations`, which returns the AST with a source range for each
  node, and the location of syntax errors.
- Required Lrama 0.8.1 or later. Generated Ruby frontends keep the same parser
  states.
- Actions of `%inline` rules must now assign their result to `$$`, as Lrama 0.8.1
  requires. Reading the value of an inline rule that does not is an error.
- Repeated `%parse-param` or `%lex-param` declarations are now an error.
- Fixed the Ruby 3.3 and 3.4 profiles losing other syntax, including splat and
  block-pass arguments, qualified constants, hash pairs, `return` values,
  `case` else branches and multiple-assignment rest targets. They now build the
  same ASTs as Ruby 4.0.
- Fixed pattern matching in the Ruby 3.3 and 3.4 profiles, which always raised
  `NoMethodError`. They now build the same pattern nodes as Ruby 4.0.
- Fixed the Ruby 3.3 and 3.4 profiles dropping block parameters and most
  optional, rest, keyword and block parameters of methods and lambdas. Parameter
  reads inside a body are now local reads.
- Fixed block parameters that dropped a default before a rest parameter
  (`|a = 1, *b|`), rest and post names in destructuring (`|(a, *b, c)|`) and
  block-local variables after the first (`|a; x, y|`).
- Fixed `%i[]` and `%I[]` elements and `self` in the Ruby 3.3 profile, which were
  strings and the symbol `:self`.
- Fixed Ruby 4.0 pattern matching ASTs that silently dropped syntax: qualified
  array and find patterns (`Point[x, y]`), top-level lists (`in a, b`),
  parenthesized patterns, range ends and string keys. Array patterns with three
  or more elements no longer raise `TypeError`.
- Constants in patterns are now `:value` patterns instead of `:variable`, and
  qualified `:array` and `:find` patterns append their constant to `values`.
- Anonymous rests are now `Pattern(:rest, [nil])` in array and hash patterns,
  and `**nil` is `Pattern(:no_rest, [])`.
- `value in pattern` now has explicit `true` and `false` branches, which
  distinguishes it from `value => pattern`.
- Variables captured by a pattern are now local reads in its guard.
- Generated frontends now use the grammar of `parse.y` without extra rules or
  precedence, which bound some `do` blocks to the wrong call.
- Rewrote heredoc reading. Several heredocs on a line, heredocs in
  interpolations, any quoted delimiter and code after the delimiter now work.
- Local variables now follow Ruby's scopes and source order. A name read before
  its assignment is a `BareCall`, and `foo -1`, `foo [1]`, `foo /1/` and similar
  code depends on whether `foo` is a local variable.
- Interpolations end at their closing brace even when they contain a brace or a
  quote in a regexp, character, comment or nested literal.
- Fixed `in key:` and `def name key:` reading the next line as the value.
- Added the leading `&&`, `||`, `and` and `or` of Ruby 4.0, and leading `&.`.
- Fixed operators and keywords as method names, `$;`, `$,` and other special
  globals, `=begin` comments, `retry if`, `a = *b, c`, `{Constant:}`,
  `def name(a) -a end`, compound escapes such as `"\M-\C-a"`, line
  continuations in regexps and the encoding of literals in US-ASCII sources.
- Values after a splat are now separate arguments and elements: `f(*a, 1)` has
  the arguments `Splat(a)` and `1` instead of a second `Splat` of an array.
- A method body of only `nil` now keeps its `Literal(nil)`.
- Generated frontends no longer print method redefinition warnings with `ruby -w`.

## [2.0.0]

- Added optional structured AST output for lexical class, module, instance
  method and singleton method definitions, with source-order nesting and
  separate occurrences for reopened classes and modules.
- Supported namespaced generated frontend class names through the API and CLI.
- Improved Ruby AST compatibility for method parameters, local scopes, pattern
  matching, splats, interpolation, control flow and command calls.
- Added a usage guide and an AST comparison benchmark that separates parse
  success from AST agreement and records unsupported comparisons explicitly.
  Added optional Ractor checks and a `--disable-gc` switch for experiments.
- Reduced the pinned grammar's generated standalone frontend from about 450 KB
  to about 190 KB by compressing parser tables and omitting unused rule data.
- Refactored Ruby parser and frontend generation into focused internal
  components without changing the default detailed AST output.
- Preserved Ruby 3.3 unsupported-rule metadata in generated frontends.
- Fixed quote-specific escapes, escaped word boundaries and percent-regexp
  delimiter escapes in generated Ruby frontends. Interpolated `%W` and `%I`
  now fail explicitly instead of silently losing their interpolation.
- Temporarily represent keyword arguments with Hash-shaped AST nodes while
  RubyVM::AbstractSyntaxTree is used as the comparison oracle. This
  representation may later be split into dedicated keyword-argument nodes as
  Arpaka's semantic AST becomes the canonical model.

## [1.0.0] - 2026-09-19

- Added frontend generation directly from a Ruby `parse.y` file.
- Added source profiles for the Ruby 3.3 and Ruby 3.4 grammars.
- Loaded Ruby's canonical token definitions from `defs/id.def` when generating
  frontends from a Ruby source tree.
- Made generated runtime extensions depend on the selected source profile.

## [0.1.1] - 2026-09-15

- Changed Ruby source profile mismatches and unknown Action IDs from generation
  errors to warnings.

## [0.1.0] - 2026-09-15

- Initial release of the `Lrama::Ruby` backend for generating standalone Ruby
  parsers from Lrama grammars.
- Added `Arpaka` frontend generation from a pinned Ruby source tree, including
  its standalone lexer, AST, builder and Action mappings.
- Added parser compilation in isolated Ruby Boxes, recognizer generation and
  support for retaining error productions.
- Added a Ruby action scanner and compatibility coverage using Rails and Ruby
  Trick programs.
