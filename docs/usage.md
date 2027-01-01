# Arpaka usage guide

Arpaka has two related roles:

- `Lrama::Ruby` generates standalone parsers from Yacc-style grammars.
- `Arpaka` generates a standalone Ruby source frontend whose `parse` method
  returns an AST.

This guide focuses on the Ruby frontend. The frontend is experimental and
partial; successful parsing does not imply that every Ruby construct is
represented completely in the AST.

## Requirements and execution model

Arpaka requires Ruby 4.0 or later. Generation and compilation use Ruby Box to
isolate Ruby-specific Lrama extensions, so start the generator with
`RUBY_BOX=1`:

```sh
RUBY_BOX=1 bundle exec ruby your_script.rb
```

When using the checkout before installing the executable, use
`RUBY_BOX=1 bundle exec ruby -Ilib exe/arpaka ...`. An installed gem exposes
the `arpaka` executable directly.

Generation requires either a Ruby source tree or a `parse.y` file. Arpaka
does not download Ruby sources. The source-tree mode expects the files used by
the selected source profile: `parse.y`, `COPYING`, and `BSDL`. The profiles are pinned to Ruby v4.0.10,
v4.1.0 and the development revision
`37d60dd3241d5fdb10ca43f36077f5d556ae1b8d` between them; a different checkout may
produce checksum warnings or fail generation.

The generated frontend is a single Ruby file. At runtime it needs Ruby 4.0 or
later, but it does not need the Arpaka or Lrama gems, Ruby Box, the grammar
files, network access, or filesystem writes. Requiring the generated file
defines the requested parser class and its AST classes.

## Ruby API

Require Arpaka in the process that performs generation or compilation:

```ruby
require "arpaka"
```

### Generate standalone source

`Arpaka.generate` returns the complete frontend source as a string. It requires
exactly one of `ruby_source:` and `parse_y:`:

```ruby
code = Arpaka.generate(
  ruby_source: "/path/to/ruby",
  class_name: "MyRubyParser"
)
File.write("local/tmp/my_ruby_parser.rb", code)
```

For a `parse.y`-only input:

```ruby
code = Arpaka.generate(
  parse_y: "/path/to/parse.y",
  class_name: "MyRubyParser"
)
File.write("local/tmp/my_ruby_parser.rb", code)
```

`class_name` defaults to `RubyParser` and accepts either one Ruby constant name
or a namespace path such as `MyLibrary::RubyParser`. Arpaka parses the name as
one or more constant components separated by exactly `::`; each component must
start with an uppercase ASCII letter and may continue with ASCII letters,
digits, or underscores. Empty components, malformed separators, numeric or
lowercase components raise `Arpaka::Error` with the invalid component described.
Arpaka emits the required nested modules. Generation validates the generated
source in an isolated Ruby Box before returning it.
For example, `class_name: "A::B::Parser"` generates `module A`, nested
`module B`, and the `Parser` class. The returned source can be loaded normally,
and `Arpaka.compile` returns the leaf `A::B::Parser` class from its isolated Box.

### Compile in memory

`Arpaka.compile` generates the same source and evaluates it in a new Ruby Box.
It returns the generated parser class:

```ruby
frontend = Arpaka.compile(
  ruby_source: "/path/to/ruby",
  class_name: "A::B::Parser"
)

tree = frontend.parse("value = 1\nvalue + 2", filename: "example.rb")
```

Each call to `parse` creates fresh parser and local-variable state. The
`filename:` keyword is retained for diagnostics and defaults to the parser's
normal filename value when omitted.

### Parse with a generated frontend

The generated class exposes:

```ruby
require_relative "local/tmp/my_ruby_parser"

tree = MyLibrary::RubyParser.parse("a = 1\na + 2", filename: "example.rb")
```

`parse(source, filename:)` accepts Ruby source text and returns an AST rooted
at `MyRubyParser::AST::Program`; the generated runtime defaults `filename` to
`"(ruby)"` when it is omitted. The parser, lexer, and builder are internal
implementation details; callers do not provide tokens. Parsing state is not
shared between calls.

### Source locations

Use `parse_with_locations(source, filename:)` to obtain the same AST with a
source range index. It works with detailed and structured output.

```ruby
source = "value = 1\nvalue"
result = MyLibrary::RubyParser.parse_with_locations(source, filename: "example.rb")
node = result.ast.statements.last
span = result.location(node)
source.byteslice(span.start_offset...span.end_offset) # => "value"
span.start_line                                       # => 2
span.start_column                                     # => 0
```

Ranges use zero-based byte offsets and byte columns, one-based lines, and an
exclusive end. `result.location` without an argument covers the whole source.
Look up nodes from `result.ast` by identity, so equal nodes at different positions
have distinct ranges.

Ranges follow `RubyVM::AbstractSyntaxTree` where it has a matching node. A heredoc
covers only its header, such as `<<~TEXT`, and a `when` or `rescue` clause extends
to the last clause that follows it. A node created during normalization, such as
the negation of `unless`, covers the nodes it was made from. The parameters of a
block that declares none, including implicit ones such as `_1` and `it`, have no
range, so `location` returns `nil`. Syntax errors
raised by `parse_with_locations` expose the offending token range as
`error.location` when available.

### Structural Tree output

Structural Tree is a lightweight structural projection built from the detailed
AST. It keeps the definitions and their lexical nesting, while omitting syntax
details that are not needed by the structural consumer. It is therefore a
separate output representation, not a simplified AST contract.

Pass `ast_type: :structured` to `Arpaka.generate` or `Arpaka.compile`, or use
`--ast-type structured` with `arpaka generate`. The default is `:detailed`.
Both modes use the same `class_name` and generated frontend class.

```ruby
frontend = Arpaka.compile(ruby_source: "/path/to/ruby",
  class_name: "MyRubyParser", ast_type: :structured)
tree = frontend.parse("class Widget < Base; def self.build; end; end",
  filename: "widget.rb")

tree.filename                         # => "widget.rb"
tree.children.first.name              # => :Widget
tree.children.first.superclass        # => :Base
tree.children.first.children.first.kind # => :singleton
```

The generated `MyRubyParser::AST` module defines these immutable
`Data` nodes:

| Node | Fields |
| --- | --- |
| `Source` | `filename`, `children` |
| `Class` | `name`, `superclass`, `children` |
| `Module` | `name`, `children` |
| `Method` | `name`, `kind`, `receiver`, `children` |

The detailed parser nodes (`AST::Program`, `AST::ClassDef`, `AST::ModuleDef`,
and others) remain defined in the same module; `parse` returns the structured
nodes in this mode.

`kind` is `:instance` or `:singleton`. `receiver` is `nil` for an instance
method; for a singleton method it is `:self`, a simple receiver name, or `nil`
when the receiver is an expression. Simple class, module, and superclass names
are symbols; qualified constant paths are strings such as `"A::B"` or
`"::A::B"`. A dynamic superclass is `nil`. The superclass is separate from
`children`, which holds lexically nested definitions in source order. Each
class or module reopen is a separate node. The source root carries the supplied
filename, defaulting to `"(ruby)"`. Use `parse_with_locations` to look up the
source ranges of projected definitions.

Structured output includes declarations inside control flow and method bodies,
but excludes calls such as `define_method`, mixins, reference resolution, and
expression details. Use the default detailed AST for deeper analysis. The
structured frontend includes the detailed AST runtime to build its projection,
so its generated Ruby file is larger than the default detailed frontend.

Generated frontends raise these generated error classes:

- `MyRubyParser::ParseError` for syntax errors; it exposes `token` and `state`.
  `state` is nil when the grammar accepts the code but Ruby does not, as in
  `->() { it }` and `/(/`. The message for an invalid regexp has its position even
  without `parse_with_locations`.
- `MyRubyParser::UnsupportedSyntax` for an upstream grammar rule that is not
  mapped; it exposes `rule` and `upstream line` information.
- `MyRubyParser::LexerError` for lexer failures; it includes filename, line,
  and byte-column information. An unknown regexp option, as in `/a/z`, is one.
- All of these inherit from `MyRubyParser::Error`.

The former `Arpaka.parse`, `Arpaka.parse_source`, and `Lrama::Ruby.parse`
frontends are not part of this API. Generate or compile a frontend first.

## Command-line generation

`arpaka generate --source-dir` generates a frontend from a source tree. The files
in the tree decide which frontend is used; only Ruby is supported so far. An
output path is required:

```sh
RUBY_BOX=1 bundle exec arpaka generate \
  --source-dir /path/to/ruby \
  --class-name MyLibrary::RubyParser \
  --output lib/my_library/ruby_parser.rb
```

A single grammar file does not tell which frontend it needs, so name it. `parse.y`
does not need the rest of the Ruby source tree:

```sh
RUBY_BOX=1 bundle exec arpaka ruby generate /path/to/parse.y \
  --class-name MyRubyParser \
  --output lib/my_library/ruby_parser.rb
```

The output directory must already exist. Existing output is preserved unless
`--force` is supplied. Output is written through a temporary file and is only
published after generation succeeds, so a failed generation leaves an existing
frontend intact. The generated file includes the source profile, generator
version, and license notices.

The `custom` frontend generates a parser from your own grammar with Ruby actions:

```sh
RUBY_BOX=1 bundle exec arpaka custom generate /path/to/parser.y \
  --class-name MyParser \
  --output lib/my_library/parser.rb
```

The forms from before Arpaka 2.3 (`arpaka generate --ruby-source DIR`,
`arpaka generate --parse-y FILE` and `arpaka sample generate -y FILE`) still work
and will be removed in Arpaka 3.0.

## Checking a grammar

`arpaka check` reports problems of a grammar without generating a parser:

```sh
RUBY_BOX=1 bundle exec arpaka ruby check /path/to/parse.y
RUBY_BOX=1 bundle exec arpaka custom check /path/to/parser.y --conflicts
RUBY_BOX=1 bundle exec arpaka check --source-dir /path/to/ruby
```

| Option | Frontends | Reports | Result |
| --- | --- | --- | --- |
| `--conflicts` | all | shift/reduce conflicts other than the number in `%expect`, and all reduce/reduce conflicts | error |
| `--missing-actions` | `ruby` | rules without an Action, which raise `UnsupportedSyntax` in the generated frontend | error |
| `--upstream-changes` | `ruby` | files that differ from the Ruby source recorded in Arpaka | warning |
| `--style` | all | warnings of Lrama, such as empty rules without `%empty` | warning |

Without an option, all checks of the frontend run. The exit status is 1 if there is
an error and 0 if there are only warnings. A grammar that cannot be read, for example
because of a syntax error or an undefined symbol, always fails. So does invalid Ruby
in a grammar for the `custom` frontend.

`--missing-actions` does not report the few rules that Arpaka is known not to support.
The `parse.y` of the Ruby releases has `--style` warnings too.

## Frontend scope and limitations

The frontend currently covers literals, assignments, calls, collections, and
parts of control flow, blocks, methods, classes, modules, and related Ruby
syntax. It is intended to expose a useful AST, not to promise full Ruby
language equivalence.

Important limitations include:

- The frontend accepts some source that Ruby rejects, such as `yield` outside a
  method or `return key: value`. It checks a program only for some
  of the errors that Ruby reports.
- A syntax error stops the parser. There is no error recovery.
- Unsupported upstream grammar rules raise `UnsupportedSyntax`.
- Ruby grammar revisions other than the pinned source profile are not
  automatically supported.

These limitations are why the compatibility benchmark compares normalized ASTs
and reports unsupported or ambiguous cases separately from successful parses.

This frontend is distinct from the generic `Lrama::Ruby` backend. The generic
backend still accepts a Yacc-style grammar and returns a parser source string
from `Lrama::Ruby.generate`, or a parser class from `Lrama::Ruby.compile`.

## Parsing speed benchmark

The parsing benchmark measures frontend generation separately from loading the
generated file and parsing representative inputs. Run it from the repository
root with:

```sh
RUBY_BOX=1 bundle exec rake benchmark:parse
```

`benchmark/parse.rb` uses three generated inputs:

- `small`: `value = 1\n`;
- `medium`: 100 assignments followed by `value100 + 1`;
- `large`: 1,000 assignments followed by `value1000 + 1`.

Set `RUBY_SOURCE` to benchmark generation from another Ruby source tree. If it
is unset, the benchmark uses the repository's `vendor/ruby` source. Set
`ITERATIONS` to change the number of measured parse calls; it defaults to 100
and must be positive:

```sh
RUBY_BOX=1 RUBY_SOURCE=/path/to/ruby ITERATIONS=250 \
  bundle exec rake benchmark:parse
```

The benchmark has two processes and two measurement phases. The generator
process measures one `Arpaka.generate` call for the normal AST output and one
for the Structural Tree output. It then writes both generated frontends to
temporary files and starts a fresh runtime process with Ruby Box disabled. That
runtime process measures:

The API calls the normal output `ast_type: :detailed`; the benchmark labels it
simply `AST` so the output describes the result rather than the implementation
option name.

- loading the generated file, including reading and defining its classes;
- the first parse for each input for both AST outputs;
- 100 warmup parses, followed by the configured number of warm parses, for both
  AST outputs;
- `RubyVM::AbstractSyntaxTree.parse` for the same inputs, when RubyVM AST is
  available; and
- `Prism.parse` for the same inputs.

Process startup is not included in the timed calls, and loading Prism itself is
outside the Prism measurements. The runtime process uses `--yjit` when YJIT is
already enabled in the invoking Ruby. Each result prints total elapsed time and
average milliseconds per call. The 100-call warmup is benchmark setup rather
than a user-facing option, allowing YJIT to compile frequently called paths
before measurement. Generation and file loading are reported
separately because generation is a one-time cost when a frontend is built, not
a cost paid by every later `parse` call.

RubyVM AST and Prism return different AST representations from Arpaka. Their
numbers are useful reference points for the same input and environment, but
they are not a guarantee of equivalent work, equivalent semantics, or a
benchmark ranking. Arpaka performs frontend-specific lexing, parsing, AST
construction, and normalization, so compare results only with the same Ruby
version, CPU, YJIT setting, input sizes, source profile, and `ITERATIONS`.

The README's historical reference run used Ruby 4.0.6 on x86_64 Linux with
YJIT disabled and Prism 1.9.0. It measured the normal AST output only; rerun
the benchmark to record comparable Structural Tree numbers. Historical
measurements are not service-level targets. Self-hosted elapsed time varies
with CPU, Ruby version, YJIT, source profile, and input shape; record the
complete output from your own run when comparing changes.

### Current reference result

On 2026-11-11, Ruby 4.0.9 on x86_64 Linux with YJIT disabled and Prism 2.1.0
produced the following result with 100 measured iterations and 100 warmup
calls:

| Input | Arpaka AST (warm) | Arpaka Structural Tree (warm) | RubyVM AST | Prism |
| ---: | ---: | ---: | ---: | ---: |
| 10 bytes | 0.057 ms | 0.066 ms | 0.001 ms | 0.002 ms |
| 1,697 bytes | 6.451 ms | 7.034 ms | 0.067 ms | 0.098 ms |
| 18,800 bytes | 70.461 ms | 77.258 ms | 0.882 ms | 1.139 ms |

Frontend generation took 1.729s for the normal AST and 1.702s for Structural
Tree. Loading the generated files took 11.665ms and 9.560ms, respectively.
The first Arpaka parse took 0.199ms, 6.512ms and 78.562ms for the normal AST,
and 0.178ms, 6.508ms and 72.671ms for Structural Tree.
The YJIT-enabled reference result is documented in
[docs/benchmark.md](benchmark.md).

## AST compatibility benchmark

`benchmark/compatibility.rb` compares the generated frontend with
`RubyVM::AbstractSyntaxTree` for every `.rb` file in explicitly supplied local
corpora. It parses source files; it does not execute them. Rails, Trick, and
other external repositories are read-only inputs and are not downloaded or
packaged by Arpaka.

### Prepare a frontend

Generate the frontend once in a Ruby Box. Reuse it for the comparison so
generation time is not mixed into parser comparison time:

```sh
RUBY_BOX=1 bundle exec ruby tool/ruby/grammar.rb \
  --output local/tmp/compatibility-frontend.rb \
  --class-name CompatibilityFrontend \
  --force
```

Alternatively, omit `--frontend` below and pass `--ruby-source`; the runner
will generate a frontend itself and therefore must run with `RUBY_BOX=1`.

### Build and use a RubyVM reference cache

The comparison runner requires `--reference-cache`. The cache is JSONL keyed by
corpus name, relative path, and source SHA256. Each `type: "reference"` record
contains the normalized RubyVM tree and a status. A changed corpus file does
not silently reuse an old tree: its SHA256 no longer matches and the run
reports a reference-cache miss as an error.

`benchmark/compatibility.rb` reads this cache; it does not create RubyVM
reference records during a normal comparison. Generate the cache as a separate
oracle step using the same Ruby version as the comparison. A minimal local
example is:

```ruby
# Save as local/tmp/build-reference-cache.rb and run with:
# bundle exec ruby -Ilib local/tmp/build-reference-cache.rb
require "digest"
require "json"
require_relative "../../benchmark/compatibility/normalizer"

corpora = {
  "rails" => "/path/to/rails",
  "trick25" => "/path/to/trick2025",
  "trick22" => "/path/to/trick2022",
  "trick18" => "/path/to/trick2018",
  "trick15" => "/path/to/trick2015",
  "trick13" => "/path/to/trick2013"
}
normalizer = Compatibility::Normalizer.new

File.open("local/tmp/arpaka-reference-all.jsonl", "w") do |out|
  corpora.each do |name, root|
    Dir.glob(File.join(root, "**", "*.rb")).sort.each do |path|
      source = File.binread(path).force_encoding(Encoding::UTF_8)
      relative = path.delete_prefix(File.expand_path(root) + File::SEPARATOR)
      record = {
        "type" => "reference", "corpus" => name, "path" => relative,
        "sha256" => Digest::SHA256.hexdigest(source), "status" => "ok",
        "elapsed_seconds" => 0.0
      }
      begin
        tree = RubyVM::AbstractSyntaxTree.parse(source, keep_script_lines: false)
        value = normalizer.rubyvm(tree.children.fetch(2))
        record["tree"] = value.is_a?(Array) && value.first == :sequence ? value :
          [:sequence, value.nil? ? [] : [value]]
      rescue SyntaxError => error
        record["status"] = "parse_failure"
        record["reason"] = "#{error.class}: #{error.message}"
      rescue Compatibility::Unsupported => error
        record["status"] = "unverified"
        record["side"] = error.side.to_s
        record["reason"] = error.detail
      rescue StandardError => error
        record["status"] = "error"
        record["reason"] = "#{error.class}: #{error.message}"
      end
      out.puts(JSON.generate(record, max_nesting: false))
    end
  end
end
```

The oracle step must use the same corpus revisions and Ruby runtime as the
comparison. The cache may also be compressed as `.xz`; the runner invokes
`xz -dc` when the path ends in `.xz`.

### Run the comparison

Pass one `--corpus NAME=PATH` per source tree. The names become part of the
cache key and report. A corpus can also be one Ruby file, but a directory is
recursively scanned for `.rb` files:

```sh
bundle exec ruby -Ilib benchmark/compatibility.rb \
  --frontend local/tmp/compatibility-frontend.rb \
  --corpus rails=/path/to/rails \
  --corpus trick25=/path/to/trick2025 \
  --corpus trick22=/path/to/trick2022 \
  --corpus trick18=/path/to/trick2018 \
  --corpus trick15=/path/to/trick2015 \
  --corpus trick13=/path/to/trick2013 \
  --reference-cache local/tmp/arpaka-reference-all.jsonl \
  --threads 32 \
  --parallel thread \
  --report local/tmp/arpaka-compatibility.jsonl
```

If the frontend was generated with a namespace, pass its complete constant
path with `--frontend-class`:

```sh
RUBY_BOX=1 bundle exec ruby -Ilib benchmark/compatibility.rb \
  --frontend local/tmp/a_b_parser.rb \
  --frontend-class A::B::Parser \
  --corpus fixture=benchmark/fixtures \
  --reference-cache local/tmp/fixture-reference.jsonl \
  --threads 32 --parallel thread
```

The runner and worker resolve each component of this path with `const_get`, so
the frontend can define `A::B::Parser` directly. The default remains
`CompatibilityFrontend`, preserving existing commands and generated frontends.

For self-hosted runs, `--threads 32 --parallel thread` is the recommended
starting point for the large Rails/Trick corpus. The default is one Thread,
which is useful for debugging but considerably slower on a large corpus.
`--parallel ractor` is available for experimental isolation comparisons, and
`--disable-gc` is an opt-in experiment that can substantially increase heap
usage. `--timeout` controls the per-parser/file timeout and defaults to 10
seconds.

`rake test:compatibility` tests both modes. Run `--parallel ractor` without Ruby
Box and with a frontend generated beforehand: Ruby 4.0 cannot create a Ruby Box
after a Ractor has started in the same process.

The Rake wrapper accepts equivalent selections through environment variables:

```sh
CORPORA="rails=/path/to/rails trick13=/path/to/trick13" \
REPORT=local/tmp/arpaka-compatibility.jsonl \
RUBY_SOURCE=/path/to/ruby \
bundle exec rake benchmark:compatibility
```

The Rake task forwards `CORPORA`, `REPORT`, and `RUBY_SOURCE`; for explicit
thread and parallel settings, invoke `benchmark/compatibility.rb` directly.

### Read the report

The JSONL report contains one file record per comparison followed by a summary
record. The summary includes runtime, Git/source revisions, corpus manifests,
frontend and benchmark hashes, file count, per-corpus counts, and exit-related
totals. It also includes `elapsed_seconds` for the run and GC deltas for heap
pages, live slots, total allocations, minor GC, and major GC.

File statuses mean:

- `match`: the normalized RubyVM and Arpaka ASTs are equal.
- `accepted_mismatch`: a comparison difference explicitly accepted by the
  comparator, currently including keyword-argument representation and certain
  explicit terminal-`nil` body representations.
- `mismatch`: both sides produced comparable trees, but they differ in a way
  not accepted by the comparator.
- `unverified`: a parser or normalizer used a construct outside the comparison
  model, or required metadata is unavailable; this is not a match.
- `parse_failure`: RubyVM or Arpaka could not parse the file.
- `error`: an unexpected worker/input failure or a missing reference-cache
  record occurred.
- `timeout`: a worker exceeded the configured timeout.

The command exits 0 only when every file is `match` or `accepted_mismatch`, 1
when any comparison has another status, and 2 for invalid configuration or a
runner error. A successful parse alone is not AST compatibility.

### Self-hosted duration and baseline

Compatibility time depends on CPU, Ruby version, corpus revisions, file count,
frontend version, worker count, and GC behavior. Treat timings as local
capacity-planning hints, not guarantees. The repository's reference in
[`docs/contributes.md`](contributes.md) measured Ruby 4.0.7 against Rails and
Trick 2013, 2015, 2018, 2022, and 2025: 3,525 Ruby files with 32 workers.
The reported baselines were:

| Mode | Elapsed | Heap pages | Live slots | Minor GC | Major GC |
| --- | ---: | ---: | ---: | ---: | ---: |
| Thread | 6.85 s | 1,483 | 131,390 | 5 | 3 |
| Thread + `--disable-gc` | 6.62 s | 1,484 | 131,433 | 5 | 3 |
| Ractor | 15.66 s | 4,795 | 4,445,551 | 128 | 10 |
| Ractor + `--disable-gc` | 10.42 s | 101,705 | 131,481,029 | 2 | 1 |

Those values are the `docs/contributes.md` reference run, not a promise about
another host. Compare `elapsed_seconds` and GC fields from your own report,
along with its Ruby runtime, corpus commits, and file count.

