# frozen_string_literal: true

require "digest"
require "fileutils"
require "open-uri"

# Sources that tests parse but the repository does not contain. They are pinned
# and cached in the ignored tmp directory.
module ExternalSources
  ROOT = File.expand_path("../tmp/sources", __dir__)

  GRAMMARS = {
    "ruby_3_3" => { variable: "RUBY_3_3_PARSE_Y", revision: "343ea050023cfc0374fdea6fdf625b2f57b716a4",
      sha256: "0347b145280f89b0052aaaa506aa2022c9abdfa2c37677203d53a1a2b3e35861" },
    "ruby_3_4" => { variable: "RUBY_3_4_PARSE_Y", revision: "76cca827ab52ab1d346a728f068d5b8da3e2952b",
      sha256: "c3b4893af679eaeb5688d615cbfff0459a42077776a49df5d9514187cb56b1ec" },
    "ruby_4_1" => { variable: "RUBY_4_1_PARSE_Y", revision: "6ec03fd6c0789be6e4a4eb35ade3c0f471e764de",
      sha256: "cb43c293ba44b5020a271a96a439678be98080b4f1a14fb99d024fe3e8468a2e" }
  }.freeze

  REPOSITORIES = {
    "trick13" => { variable: "TRICK13_ROOT", url: "https://github.com/tric/trick2013",
      revision: "27b9cf33649a9a84f554a31c9b5b205fad00e159" },
    "trick15" => { variable: "TRICK15_ROOT", url: "https://github.com/tric/trick2015",
      revision: "afe06cf819b5f0133d2fc546656c680af6963a55" },
    "trick22" => { variable: "TRICK22_ROOT", url: "https://github.com/tric/trick2022",
      revision: "bb9bc225ed0c1a4122b2ea8131f091162175d1ba" }
  }.freeze

  module_function

  # The path given by the environment, else the downloaded one, else nil.
  def path(name)
    given = ENV[GRAMMARS.fetch(name) { REPOSITORIES.fetch(name) }.fetch(:variable)]
    return given if given

    cached = cache_path(name)
    cached if File.exist?(cached)
  end

  def fetch
    GRAMMARS.each { |name, source| fetch_grammar(cache_path(name), **source) unless path(name) }
    REPOSITORIES.each { |name, source| fetch_repository(cache_path(name), **source) unless path(name) }
  end

  def cache_path(name)
    source = GRAMMARS[name] || REPOSITORIES.fetch(name)
    directory = File.join(ROOT, "#{name}-#{source.fetch(:revision)[0, 12]}")
    GRAMMARS.key?(name) ? File.join(directory, "parse.y") : directory
  end

  def fetch_grammar(target, revision:, sha256:, **)
    content = URI.open("https://raw.githubusercontent.com/ruby/ruby/#{revision}/parse.y", "rb", &:read)
    actual = Digest::SHA256.hexdigest(content)
    raise "Unexpected parse.y of ruby/ruby #{revision}: #{actual}" unless actual == sha256

    FileUtils.mkdir_p(File.dirname(target))
    File.binwrite("#{target}.part", content)
    File.rename("#{target}.part", target)
  end

  def fetch_repository(target, url:, revision:, **)
    partial = "#{target}.part"
    FileUtils.rm_rf(partial)
    FileUtils.mkdir_p(partial)
    git("init", "-q", "--initial-branch=main", directory: partial)
    git("fetch", "-q", "--depth", "1", url, revision, directory: partial)
    git("checkout", "-q", "FETCH_HEAD", directory: partial)
    File.rename(partial, target)
  end

  def git(*arguments, directory:)
    system("git", *arguments, chdir: directory, exception: true)
  end
end
