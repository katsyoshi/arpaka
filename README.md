# Arpaka

<p align="center">
  <img src="assets/arpaka-logo.svg" alt="Arpaka" width="720">
</p>

<p align="center">
  Generate Ruby parsers with Lrama, and use their ASTs from Ruby.
</p>

Arpaka provides a Ruby output backend for
[Lrama](https://github.com/ruby/lrama) and a tool for generating a Ruby language
frontend. Its goal is to make Ruby syntax accessible as an AST from Ruby code.

`Lrama::Ruby` turns Yacc-style grammars with Ruby semantic actions into
standalone Ruby parsers using Lrama's LALR/IELR tables. Arpaka applies its Ruby
Action mappings to a Ruby source tree supplied by the user and emits a single
Ruby file containing the parser, lexer, AST and builder. Users choose the output
location and regenerate when updating the grammar or Actions.

The Ruby frontend is experimental and partial. The gem contains generation
support, not a bundled `parse.y` or a pre-generated Ruby frontend.

Successful parsing does not guarantee a complete or correct AST. Frontends for
Ruby 4.0 and earlier represent `f(a: 1)` and `f({a: 1})` the same way.
Interpolated words in
`%W` and `%I` are represented as interpolated strings and dynamic symbols.
The AST comparison task below records agreement separately from parse success.

## Requirements

Ruby 4.0 or later. Start the generator with `RUBY_BOX=1`: Ruby Box isolates the
Ruby-specific extensions to Lrama. `Lrama::Ruby.compile` also loads each generated
parser in a separate box, so parsers with the same class name can coexist.

Generated `.rb` files have no gem dependencies and can also be required normally
without Ruby Box.

Generation always needs Ruby 4.0 or later, but the input can also be the `parse.y`
of Ruby 3.3, 3.4, 4.0 or 4.1, passed with `--parse-y`. Those profiles target one
revision each: v3.3.10, v4.0.10, v4.1.0 and the 3.4 revision recorded in
`lib/arpaka/ruby/profiles/`.

## Installation

For local development:

```sh
bin/setup
```

To use this unreleased gem from another application's Gemfile:

```ruby
gem "arpaka", git: "https://github.com/katsyoshi/arpaka"
```

## Usage

For a detailed, task-oriented guide to the `Arpaka.generate` and
`Arpaka.compile` APIs, the CLI, standalone frontend runtime, limitations, and
the AST compatibility benchmark, see [docs/usage.md](docs/usage.md). The
summary below keeps the main README focused on the supported workflow.

Write a Yacc-style grammar with Ruby actions, such as
[examples/calculator.y](examples/calculator.y):

```yacc
%token NUMBER
%left '+'
%left '*'
%%
expression: NUMBER
          | expression '+' expression { $$ = $1 + $3 }
          | expression '*' expression { $$ = $1 * $3 }
          ;
```

Run the following Ruby code with `RUBY_BOX=1 bundle exec ruby your_script.rb`:

```ruby
require "arpaka"

path = "examples/calculator.y"
grammar = File.read(path)
parser_class = Lrama::Ruby.compile(grammar, filename: path, class_name: "Calculator")
parser = parser_class.new
p parser.parse([[:NUMBER, 2], ["+", nil], [:NUMBER, 3], ["*", nil], [:NUMBER, 4]])
# => 14

# Generate source without executing its semantic actions.
File.write("calculator.rb",
  Lrama::Ruby.generate(grammar, filename: path, class_name: "Calculator"))
```

`class_name` defaults to `Parser` and must be a single Ruby constant name.
The generated class exposes `parse(tokens)`. Supply an enumerable of
`[token, value]` pairs; tokens may be names (symbols or strings), string aliases,
character literals such as `"+"`, or numeric token IDs. `TOKENS` maps names to IDs.
Exhausting the enumerable signals EOF; `[0, nil]` also signals EOF explicitly.
Provide your own tokenizer to convert source text into these pairs.

`$$` is the result of an action. `$1`, `$2`, etc. refer to values on the rule's
right-hand side; named references such as `$left` and midrule actions are also
supported. An omitted action returns the first value, or `nil` for an empty rule.
Strings, comments, regular expressions and Ruby instance variables are preserved.
Dollar-prefixed names in executable action code are reserved for grammar
references, including inside Ruby interpolation. Use `$[part-name]` for a
bracketed label. `$:1` and `$:[part-name]` give the same negative offsets
from the top of the parser's value stack as in Lrama. Typed references,
`$0`, `$:$`, and special Ruby globals are unsupported.

Unexpected input raises the generated class's `ParseError`, exposing `token` and
`state`. Exceptions from token enumeration and semantic actions propagate to the
caller. There is no error recovery yet.

`allow_error_rules: true` permits grammars containing the reserved `error`
symbol without enabling error recovery. The default is `false`. With either
setting the parser stops at the first syntax error; supplying the reserved
error token from a lexer is rejected. This option is useful when incrementally
porting a grammar whose recovery rules must remain present.

### Building an AST

[examples/calculator_ast.y](examples/calculator_ast.y) uses Ruby actions to
build an abstract syntax tree instead of evaluating arithmetic. This example
represents a number as `[:number, value]` and a binary operation as
`[:binary, operator, left, right]`. The grammar defines this AST format;
the backend does not impose a node type.

```ruby
path = "examples/calculator_ast.y"
parser = Lrama::Ruby.compile(File.read(path), filename: path,
  class_name: "CalculatorAst").new

tree = parser.parse([[:NUMBER, 2], ["+", nil], [:NUMBER, 3], ["*", nil], [:NUMBER, 4]])
p tree
# => [:binary, :+, [:number, 2], [:binary, :*, [:number, 3], [:number, 4]]]
```

Run this after requiring `arpaka`, with `RUBY_BOX=1`. Supply tokens from
your own lexer, or pass a token array as above. The default parser mode runs
the actions and returns the root node. Precedence and associativity determine
the tree's shape. Parentheses affect grouping but are omitted from the AST by
the action `$$ = $2`. Evaluation or compilation of the resulting tree belongs
to the application; even `1 / 0` produces a tree without performing division.

### Generating a Ruby frontend

Provide a Ruby source tree containing `parse.y`, `COPYING` and `BSDL`.
Arpaka does not download Ruby sources.
The source profiles target ruby/ruby v4.0.10, v4.1.0 and the development revision
`37d60dd3241d5fdb10ca43f36077f5d556ae1b8d` between them, which was the only one
before Arpaka 2.2.0; other revisions are not automatically supported. Input
checksums and expanded rule mappings are checked before applying Actions. Changed
input files are reported, and so are rules without an Action. The generated frontend
raises `UnsupportedSyntax` when it parses code that uses such a rule.

```sh
RUBY_BOX=1 bundle exec arpaka generate \
  --ruby-source /path/to/ruby \
  --class-name MyRubyParser \
  --output lib/my_library/ruby_parser.rb
```

The output directory must already exist. `--class-name` defaults to
`RubyParser` and accepts a constant name or a namespace path such as
`MyLibrary::RubyParser`; each component must be a valid Ruby constant name.
Existing output files are preserved unless `--force` is supplied. A failed
generation leaves the previous file intact. A new output file has the permissions
that the umask allows, and `--force` keeps those of the file it replaces. A
symbolic link given as the output is replaced by a file with the permissions of
the link's target, and the target is not changed. The output includes its source
profile, generator version and copyright/license notices.

When only `parse.y` is available, Arpaka can generate the same parser without
the rest of the Ruby source tree:

```sh
RUBY_BOX=1 bundle exec arpaka generate \
  --parse-y /path/to/parse.y \
  --class-name MyRubyParser \
  --output lib/my_library/ruby_parser.rb
```

This mode embeds Arpaka's own copy of the license notices and does not check the
input against the recorded checksums. Prefer `--ruby-source` when the Ruby source
tree is available.

`arpaka sample generate` generates a parser from your own grammar with Ruby
actions, like `Lrama::Ruby.generate`:

```sh
RUBY_BOX=1 bundle exec arpaka sample generate -y /path/to/parser.y \
  --class-name MyParser \
  --output lib/my_library/parser.rb
```

The commands that name a frontend (`arpaka ruby` and `arpaka custom`),
`arpaka check` and `--source-dir` are experimental. They are planned to become
official in Arpaka 3.0 and may change until then.

```sh
RUBY_BOX=1 bundle exec arpaka ruby generate /path/to/parse.y \
  --output lib/my_library/ruby_parser.rb
RUBY_BOX=1 bundle exec arpaka custom generate /path/to/parser.y \
  --output lib/my_library/parser.rb
RUBY_BOX=1 bundle exec arpaka generate --source-dir /path/to/ruby \
  --output lib/my_library/ruby_parser.rb
```

`arpaka ruby check FILE` and `arpaka custom check FILE` report problems of a grammar,
such as shift/reduce conflicts and rules without an Action, without generating a
parser. See [the usage guide](docs/usage.md#checking-a-grammar).

The consumer only needs the generated file and Ruby 4.0 or later:

```ruby
require_relative "lib/my_library/ruby_parser"

tree = MyRubyParser.parse("a = 1\na + 2", filename: "example.rb")
# MyRubyParser::AST::Program containing the assignment and addition
```

`parse` takes Ruby source and returns an AST. The parser, lexer and builder are
internal; callers do not need to supply tokens. Each call has fresh parsing and
local-variable state. No Arpaka/Lrama gem, Ruby Box, grammar files, network access
or filesystem writes are needed at runtime.

For a lightweight tree of lexical definitions, add `--ast-type structured` to
`arpaka generate`, or pass `ast_type: :structured` to `Arpaka.generate` or
`Arpaka.compile`. The generated class name stays the same. Its `parse` method
returns `AST::Source` with a filename and children for class, module,
instance method, and singleton method declarations. Reopened classes and modules
remain separate occurrences. See [the usage guide](docs/usage.md#structured-ast-output)
for the node fields and limitations.

For generation from Ruby, `Arpaka.generate` returns that same standalone source.
To try a frontend in memory, use `Arpaka.compile`; both require `RUBY_BOX=1`:

```ruby
require "arpaka"

frontend = Arpaka.compile(ruby_source: "/path/to/ruby", class_name: "MyRubyParser")
tree = frontend.parse("a = 1")

code = Arpaka.generate(ruby_source: "/path/to/ruby", class_name: "MyRubyParser")
File.write("ruby_parser.rb", code)
```

The former `Arpaka.parse`, `Arpaka.parse_source` and `Lrama::Ruby.parse`
APIs have been replaced by explicitly generating or compiling a frontend.
The generic `Lrama::Ruby.generate` and `Lrama::Ruby.compile` APIs are unchanged.

This is not a complete Ruby frontend. Existing support includes literals,
assignments, calls, collections and portions of control flow and definitions.
Some constructs parse without preserving all their semantics in the current
AST. Use `parse_with_locations` to look up source ranges for parsed nodes.
Known unported rules raise
`MyRubyParser::UnsupportedSyntax`, exposing `rule` and upstream `line`.
Syntax errors raise `MyRubyParser::ParseError`, exposing `token` and `state`.
Lexer failures raise `MyRubyParser::LexerError` with filename, line and byte
column. These inherit from the generated `MyRubyParser::Error`.

The generated frontend has also been exercised against real-world source. On
Ruby 4.0.6, it parsed all 3,436 Ruby files in a local Rails checkout. This is
the practical compatibility signal for the current frontend. Ruby's Trick
contest programs are kept as a separate language-compatibility challenge: the
frontend currently parses 12 of 23 Ruby files in the `trick18` checkout, while
the remaining files use deliberately adversarial syntax that is not yet
represented by the current Action mappings. These are smoke-test results, not
a claim of complete Ruby language coverage.

## Current scope

Supported: precedence and associativity, `%prec`, `%empty`, `%start`, `%expect`,
LALR/IELR tables, and Lrama's standard parameterized rules. Standard list rules
retain Lrama's default semantic actions; they do not automatically build arrays.
Ruby actions in `%rule %inline` must assign their result to `$$`.
Unresolved conflicts fail generation unless the shift/reduce count matches
`%expect`; reduce/reduce conflicts always fail. A conflict error identifies
the parser state, lookahead tokens, and competing shifts or grammar rules.

The Ruby backend rejects grammar locations, typed values/`%union`, C code
sections, printers, destructors and error-recovery directives.
Use plain Ruby values in actions; C actions are not translated into Ruby.
A Ruby action scanner handles semantic action tokens; Bison is not required.

### Ruby parser hooks and parameters

- `%parse-param { context }` adds a positional argument after the token
  input. Its name is available in Ruby actions and `%initial-action`, and
  its value is passed as the final argument to the parser hooks.
- `%lex-param { input }` takes the next positional argument. With this
  directive, supply a callable as the first argument to `parse`. It receives
  the lex parameter and returns an enumerable of token pairs. When both
  declarations use the same name, `parse` takes one shared argument.
- `%initial-action { ... }` runs Ruby code before token enumeration begins.
- `%after-shift method_name`, `%before-reduce method_name` and
  `%after-reduce method_name` call Ruby methods on the parser instance.
  Reduction hooks receive the length of the right-hand side before any
  parse parameter. Define the methods in `%code ruby { ... }` or in a
  subclass of the generated parser.

### Inspecting a C grammar

Use `mode: :recognizer` to generate a standalone recognizer from a grammar with
C actions. This mode uses Lrama's C action lexer and deliberately omits all
semantic actions, prologues, epilogues, hooks, printers and destructors. Type and
location declarations do not produce runtime values. Error recovery is not
performed: unexpected input still raises `ParseError`. Conflicts are checked
as in the default `mode: :parser`.

```ruby
code = Lrama::Ruby.generate(File.read("parse.preprocessed.y"),
  class_name: "RubyRecognizer", mode: :recognizer)
File.write("ruby_recognizer.rb", code)
```

`parse(tokens)` returns `true` when the token stream is accepted. This mode is
for inspecting grammar tables; it does not build an AST or preserve checks and
lexer state changes performed by C actions. You must supply the token stream.
It does not by itself parse Ruby source text.

For Ruby's upstream `parse.y`, first run Ruby's `tool/id2token.rb` with
`defs/id.def` from the same revision. This is the preprocessing step used by
Ruby's build to replace `RUBY_TOKEN(...)` with numeric token IDs:

```sh
ruby /path/to/ruby/tool/id2token.rb /path/to/ruby/parse.y > parse.preprocessed.y
```

## Development

```sh
RUBY_BOX=1 bundle exec rake
RUBY_BOX=1 bundle exec rake test
RUBY_BOX=1 bundle exec rake test:property
RUBY_BOX=1 bundle exec rake ruby:check
RUBY_BOX=1 OUTPUT=/path/to/frontend.rb bundle exec rake ruby:generate
RUBY_BOX=1 bundle exec rake benchmark:parse
```

The first `rake test` downloads the Ruby 3.3 and 3.4 grammars and three small TRICK
repositories, pinned to fixed revisions, into `tmp/sources`. Later runs use that copy.

Development commands default to the source fixture in `vendor/ruby`, a pinned
development revision between Ruby 4.0 and 4.1. Those of the v4.0.10 and v4.1.0
releases are in `vendor/ruby-4.0` and `vendor/ruby-4.1`.
In an uninstalled checkout, invoke the CLI with
`RUBY_BOX=1 bundle exec ruby -Ilib exe/arpaka generate ...`.
Set `RUBY_SOURCE` to select another source directory, such as `vendor/ruby-4.1`. Normal CLI/API usage always
requires an explicit Ruby source tree. `ruby:check` verifies the source profile,
Action inventory, grammar transformation and generated frontend without editing
artifacts. `ruby:generate` writes the standalone frontend to `OUTPUT`.

`lib/arpaka/ruby/actions.rb` holds the Ruby Action mappings;
`lib/arpaka/ruby/upstream_rules.json` records the expected expanded upstream rules.
Update these and the source checksums together when adding support for a changed
Ruby grammar. Runtime templates live under `lib/arpaka/ruby/runtime/`.

Tests exercise the generated frontend and the generic backend. Package checks
install the gem, generate from external Ruby sources, and execute the resulting
file with gems and Ruby Box disabled. `Gemfile.lock` stays local and untracked.
Developer fixtures and tools are excluded from the gem.

### Property-based tests

`test/property` generates inputs with [Pbt](https://github.com/ohbarye/pbt) and
checks what must be true for all of them:

- number literals, quoted strings and heredocs are valid in the generated frontend
  if they are in RubyVM's `parse.y`, and have the same type, value and encoding;
- declarations and uses of parameters in nested scopes are valid if they are there;
- static regexps, and patterns of `case/in`, `in` and `=>`, are valid if they are
  there, and have the same source, options, encoding and structure;
- names that start with upper, title, lower or no case letters are constants,
  local variables and methods as there;
- `parse_with_locations` gives the same tree as `parse`, and ranges that are in order,
  in the source and on the text of the written values;
- parsing A, then B, then A gives the same result for A and does not change the
  first tree;
- `TableCodec` gives back the values that it compressed.

Nothing that is generated is executed. `rake test` runs 100 cases of each property.
`rake test:property` runs only these tests and downloads nothing. `PBT_CASES` sets the
number of cases of each property and `PBT_SEED` the seed, which is 1 by default:

```sh
RUBY_BOX=1 PBT_SEED=42 PBT_CASES=1000 bundle exec rake test:property
```

CI runs these tests in jobs of their own. Pull requests run 1,000 cases with the
default seed. The daily run has 10,000 cases and uses its run ID as the seed. The
summary of the run shows the seed.

A failure shows the property, the seed, the Ruby and Pbt versions, the number of the
case, the input before and after shrinking, both results and a command that
reproduces it. The inputs of a
property depend only on the seed and its name, not on the other tests or on
`PBT_CASES`. A changed generator or another version of Pbt gives other inputs, so keep
the shrunk input rather than the seed:

1. Run the command from the report.
2. Add the shrunk input to a regular test in `test/lrama`, such as `ruby_language_test.rb`.
   The input is a Ruby string literal with visible tabs and line ends.
3. Fix the bug and run the command again.

If Ruby versions disagree, name the difference and the versions in the property, like
`accepted_by_ruby_4_0` in `parameter_property_test.rb`. Do not make the comparison
weaker for other inputs. For a difference that the profile of that Ruby version
follows, exclude a failure only if its frontend agrees with the running Ruby, as
`ruby_4_1_difference?` does.

### Benchmark

Run the parsing benchmark with:

```sh
RUBY_BOX=1 bundle exec rake benchmark:parse
```

The current reference run (Ruby 4.0.9, x86_64 Linux, YJIT disabled) measured
warm parse times of 0.057/0.066 ms for the 10-byte input, 6.451/7.034 ms for
the 1,697-byte input, and 70.461/77.258 ms for the 18,800-byte input (AST /
Structural Tree). See [docs/benchmark.md](docs/benchmark.md) for the complete
method, YJIT-enabled results, comparison values, and historical results.

### AST compatibility evidence

The correctness benchmark compares the generated frontend's AST with
`RubyVM::AbstractSyntaxTree` for every `.rb` file in explicitly supplied local
source trees. It does not execute those files. Generate once with Ruby Box
enabled; the comparison runs in a separate process with Ruby Box disabled:

```sh
RUBY_BOX=1 bundle exec ruby -Ilib benchmark/compatibility.rb \
  --frontend local/tmp/compatibility-frontend.rb \
  --frontend-class CompatibilityFrontend \
  --corpus rails=/path/to/rails \
  --corpus trick13=/path/to/trick13 \
  --report local/tmp/arpaka-compatibility.jsonl
```

For a generated frontend named `A::B::Parser`, pass
`--frontend-class A::B::Parser`. The default `CompatibilityFrontend` remains
available for existing top-level frontends.

The Rake entry point accepts the same corpus selections through `CORPORA`,
with optional `REPORT` and `RUBY_SOURCE`:

```sh
RUBY_BOX=1 CORPORA='rails=/path/to/rails trick13=/path/to/trick13' \
  REPORT=/tmp/arpaka-compatibility.jsonl bundle exec rake benchmark:compatibility
```

AST comparison currently covers a basic syntax subset. A file is a match only
when both entire ASTs can be normalized and agree. Differences are mismatches,
except that keyword arguments are reported as `accepted_mismatch` when the
frontend comes from the Ruby 4.1 grammar: it represents them as
`KeywordArguments`, while `RubyVM::AbstractSyntaxTree` represents them as `HASH`.
This exception applies only in argument lists, including those of `super` and
indexing; Hash literals and `Pair` nodes are compared
normally. Unknown or ambiguous nodes make the file unverified, including
unknown nodes nested inside otherwise supported constructs. Parsing failures
and per-parser 10-second timeouts are reported separately. A successful parse
by itself never counts as AST agreement. Missing semantic information is not
reconstructed from the input or the reference parser. When absent metadata
would describe an empty parameter list or a regexp without flags, the result is
unverified rather than assuming agreement or a defect.

The JSONL report records runtime and revision information, source and generated
frontend hashes, file-level outcomes, comparison diagnostics, and totals. These
identify the exact inputs and distinguish complete matches, accepted
representation differences and comparisons that remain unsupported. Internal
comparison errors are also distinct from parser failures. The timeout includes
worker startup and AST normalization. Exit status is 0 when every file is a
match or accepted mismatch, 1 for any other mismatch, unverified file, parsing
failure, timeout or internal error, and 2 for invalid configuration. The
current frontend has known semantic losses, so a corpus run can legitimately
exit with status 1. Reports are local artifacts; external
corpora are not downloaded or included in the gem.

The normal test suite checks the comparison machinery and known semantic-loss
examples. External corpus comparison is an explicit task, separate from the
speed benchmark and the default CI checks.

`rake test:compatibility` tests the comparison tool, including its Thread and
Ractor modes, and is part of the default task. The Ractor tests compare in a
separate process without Ruby Box, because Ruby 4.0 cannot create a Ruby Box after
a Ractor has started in the same process. The runner's `--parallel ractor` mode
remains experimental.

## License

[MIT](LICENSE.txt).
