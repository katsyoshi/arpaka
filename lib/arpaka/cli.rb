# frozen_string_literal: true

require "optparse"
require "tempfile"
require_relative "../arpaka"

module Arpaka
  class CLI
    SOURCE_DIR = "--source-dir"
    HELP = %w[--help -h].freeze

    def self.run(argv, out: $stdout, err: $stderr)
      new(out).run(argv.dup)
    rescue OptionParser::ParseError, Lrama::Ruby::Error, SystemCallError => error
      err.puts("arpaka: #{error.message}")
      1
    end

    def initialize(out)
      @out = out
    end

    def run(args)
      name = args.shift
      return show(usage) if HELP.include?(name)

      if name == "generate"
        generate_without_name(args)
      elsif name == "check"
        check_without_name(args)
      elsif name == "sample"
        # `sample` names the custom frontend.
        run_named(Plugins["custom"].with(class_name: "SampleParser", checks: []), args, sample: true)
      elsif Plugins[name]
        run_named(Plugins[name], args)
      else
        raise OptionParser::InvalidArgument,
          "#{"#{name}: " if name}expected generate, check or a frontend (#{Plugins.names.join(", ")})"
      end
    end

    private

    def usage
      <<~TEXT
        Usage: arpaka generate --ruby-source DIR --output FILE [options]
               arpaka generate --parse-y FILE --output FILE [options]
               arpaka sample generate -y FILE --output FILE [options]

        Experimental commands and options, planned to become official in Arpaka 3.0.
        They may change until then:
               arpaka FRONTEND generate FILE --output FILE [options]
               arpaka [FRONTEND] generate --source-dir DIR --output FILE [options]
               arpaka FRONTEND check FILE [options]
               arpaka [FRONTEND] check --source-dir DIR [options]

        Frontends: #{Plugins.names.join(", ")}
        Run `arpaka FRONTEND generate --help` or `arpaka FRONTEND check --help` for the
        options of a frontend.
        Without a frontend, the source tree of --source-dir decides which one is used.
      TEXT
    end

    def show(text)
      @out.puts(text)
      0
    end

    def run_named(frontend, args, **forms)
      commands = frontend.checks.empty? ? %w[generate] : %w[generate check]
      unless [*commands, *HELP].include?(args.first)
        raise OptionParser::InvalidArgument, "expected #{commands.join(" or ")}"
      end

      command = args.shift if commands.include?(args.first)
      command == "check" ? check(frontend, args) : generate(frontend, args, **forms)
    end

    def check_without_name(args)
      return help_without_name(args) { |frontend| check(frontend, args) } if help?(args)

      if (directory = source_directory(args))
        check(detect(directory), args)
      elsif args.empty?
        raise OptionParser::MissingArgument, SOURCE_DIR
      else
        reject_file_without_name("check", args)
      end
    end

    def detect(directory)
      frontend = Plugins.detect(directory)
      @out.puts("Using the #{frontend.name} frontend")
      frontend
    end

    def reject_file_without_name(command, args)
      raise OptionParser::InvalidArgument,
        "#{args.join(" ")}: name the frontend of the file: arpaka #{Plugins.names.join("|")} #{command} FILE"
    end

    def generate_without_name(args)
      return help_without_name(args) { |frontend| generate(frontend, args) } if help?(args)

      if (directory = source_directory(args))
        generate(detect(directory), args)
      else
        generate(Plugins["ruby"], args, ruby: true)
      end
    end

    # Help is shown even when the other arguments are wrong, so it is looked for
    # before they are parsed or used. Arguments after `--` are not options.
    def help?(args)
      args.take_while { |argument| argument != "--" }.intersect?(HELP)
    end

    # Yields the frontend of the source tree to show its help. Without a source
    # tree that names one, shows the general usage.
    def help_without_name(args)
      begin
        directory = source_directory(args)
        frontend = detect(directory) if directory && !HELP.include?(directory)
      rescue OptionParser::MissingArgument, Lrama::Ruby::Error, SystemCallError
        frontend = nil
      end
      frontend ? yield(frontend) : show(usage)
    end

    # The options that are accepted depend on the frontend, so its source tree has
    # to be known before the others are parsed.
    def source_directory(args)
      index = args.index { |argument| argument == SOURCE_DIR || argument.start_with?("#{SOURCE_DIR}=") }
      return unless index

      _, separator, directory = args[index].partition("=")
      directory = args[index + 1] if separator.empty?
      directory || raise(OptionParser::MissingArgument, SOURCE_DIR)
    end

    # `ruby:` and `sample:` add the options of `arpaka generate` and `arpaka sample
    # generate`.
    def generate(frontend, args, ruby: false, sample: false)
      arguments = { class_name: frontend.class_name }
      output = nil
      force = false
      help = false
      parser = OptionParser.new do |opts|
        opts.banner = banner(frontend, "generate", "--output FILE [options]")
        source_dir_option(opts, frontend, arguments)
        if ruby
          opts.on("--ruby-source DIR") { |v| arguments[:source_dir] = v }
          opts.on("--parse-y FILE") { |v| arguments[:file] = v }
        end
        opts.on("-y FILE", "--grammar FILE") { |v| arguments[:file] = v } if sample
        frontend.options.each do |option|
          opts.on(*[option.flag, option.values, option.description].compact) { |v| arguments[option.name] = v }
        end
        opts.on("-c NAME", "--class-name NAME", "Generated class name (default: #{frontend.class_name})") do |v|
          arguments[:class_name] = v
        end
        opts.on("-o FILE", "--output FILE", "Write the generated parser") { |v| output = v }
        opts.on("--force", "Replace an existing output file") { force = true }
        opts.on("-h", "--help", "Show usage") { help = true }
      end
      return show(parser) if help?(args)

      parser.parse!(args)
      # OptionParser also accepts abbreviations of --help.
      return show(parser) if help

      reject_file_without_name("generate", args) if ruby && !args.empty?
      take_input(frontend, args, arguments, ruby: ruby)
      raise OptionParser::MissingArgument, "--output" unless output

      write(File.expand_path(output), force: force) { Plugins.generate(frontend.name, **arguments) }
    end

    # Reports all findings of the chosen checks. Without an option, all checks run.
    def check(frontend, args)
      arguments = {}
      names = []
      help = false
      parser = OptionParser.new do |opts|
        opts.banner = banner(frontend, "check", "[options]")
        source_dir_option(opts, frontend, arguments)
        opts.separator("Checks (default: all):")
        frontend.checks.each do |check|
          opts.on(check.flag, "#{check.description}#{" (warning)" unless check.failure}") { names << check.name }
        end
        opts.separator("Other options:")
        opts.on("-h", "--help", "Show usage") { help = true }
      end
      return show(parser) if help?(args)

      parser.parse!(args)
      return show(parser) if help

      take_input(frontend, args, arguments)
      checks = names.empty? ? frontend.checks : frontend.checks.select { |check| names.include?(check.name) }
      findings = Plugins.check(frontend.name, checks: checks.map(&:name), **arguments)
      report(checks.to_h { |check| [check, findings.fetch(check.name)] })
    end

    def report(findings)
      findings.each do |check, messages|
        messages.each { |message| @out.puts("#{check.failure ? "error" : "warning"} [#{check.flag}]: #{message}") }
      end
      errors, warnings = findings.partition { |check, _| check.failure }.map { |group| group.sum { |_, messages| messages.length } }
      @out.puts("Errors: #{errors}, warnings: #{warnings}")
      errors.zero? ? 0 : 1
    end

    def source_dir_option(opts, frontend, arguments)
      return if frontend.source_files.empty?

      opts.on("#{SOURCE_DIR} DIR", "Source tree with #{frontend.source_files.join(", ")}") { |v| arguments[:source_dir] = v }
    end

    def take_input(frontend, args, arguments, ruby: false)
      arguments[:file] = args.shift unless arguments.key?(:file) || args.empty?
      raise OptionParser::InvalidArgument, args.join(" ") unless args.empty?

      check_input(frontend, arguments, ruby: ruby)
    end

    def banner(frontend, command, options)
      input = frontend.source_files.empty? ? "FILE" : "(FILE | #{SOURCE_DIR} DIR)"
      "Usage: arpaka #{frontend.name} #{command} #{input} #{options}"
    end

    def check_input(frontend, arguments, ruby:)
      return if arguments.key?(:file) ^ arguments.key?(:source_dir)

      if ruby
        raise OptionParser::InvalidArgument, "specify exactly one of --ruby-source or --parse-y"
      elsif frontend.source_files.empty?
        raise OptionParser::MissingArgument, "FILE"
      end
      raise OptionParser::InvalidArgument, "specify exactly one of FILE or #{SOURCE_DIR}"
    end

    # A replaced output keeps its permissions. Through a symbolic link these are
    # those of the target, which itself is not written. Other outputs are new
    # files, for which the umask applies.
    def output_mode(output)
      File.file?(output) ? File.stat(output).mode & 0o777 : 0o666 & ~File.umask
    end

    def write(output, force:)
      if !force && (File.exist?(output) || File.symlink?(output))
        raise Error, "Output already exists: #{output}; use --force to replace it"
      end

      source = yield
      Tempfile.create([".arpaka-", ".rb"], File.dirname(output)) do |file|
        file.write(source)
        file.flush
        file.chmod(output_mode(output))
        if force
          File.rename(file.path, output)
        else
          # Publish only the complete file, without overwriting a concurrent writer.
          File.link(file.path, output)
        end
      end
      show("Generated #{output}")
    end
  end

  module Ruby
    CLI = ::Arpaka::CLI
  end
end
