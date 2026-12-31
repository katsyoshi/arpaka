# frozen_string_literal: true

require "optparse"
require "tempfile"
require_relative "../arpaka"

module Arpaka
  class CLI
    SOURCE_DIR = "--source-dir"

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
      return show(usage) if ["--help", "-h"].include?(name)

      if name == "generate"
        generate_without_name(args)
      elsif name == "sample"
        # The name of the custom frontend before Arpaka 2.3.
        generate_named(Plugins["custom"].with(class_name: "SampleParser"), args, sample: true)
      elsif Plugins[name]
        generate_named(Plugins[name], args)
      else
        raise OptionParser::InvalidArgument,
          "#{"#{name}: " if name}expected generate or a frontend (#{Plugins.names.join(", ")})"
      end
    end

    private

    def usage
      <<~TEXT
        Usage: arpaka FRONTEND generate FILE --output FILE [options]
               arpaka [FRONTEND] generate --source-dir DIR --output FILE [options]

        Frontends: #{Plugins.names.join(", ")}
        Run `arpaka FRONTEND generate --help` for the options of a frontend.
        Without a frontend, the source tree decides which one is used.

        Older forms, kept until Arpaka 3.0:
            arpaka generate --ruby-source DIR    same as arpaka ruby generate --source-dir DIR
            arpaka generate --parse-y FILE       same as arpaka ruby generate FILE
            arpaka sample generate -y FILE       same as arpaka custom generate FILE
      TEXT
    end

    def show(text)
      @out.puts(text)
      0
    end

    def generate_named(frontend, args, **forms)
      unless ["generate", "--help", "-h"].include?(args.first)
        raise OptionParser::InvalidArgument, "expected generate"
      end

      args.shift if args.first == "generate"
      generate(frontend, args, **forms)
    end

    def generate_without_name(args)
      if (directory = source_directory(args))
        frontend = Plugins.detect(directory)
        @out.puts("Using the #{frontend.name} frontend")
        generate(frontend, args)
      elsif args.intersect?(["--help", "-h"])
        show(usage)
      else
        generate(Plugins["ruby"], args, ruby: true)
      end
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

    # `ruby` and `sample` accept the forms from before Arpaka 2.3.
    def generate(frontend, args, ruby: false, sample: false)
      arguments = { class_name: frontend.class_name }
      output = nil
      force = false
      help = false
      parser = OptionParser.new do |opts|
        opts.banner = banner(frontend)
        unless frontend.source_files.empty?
          opts.on("#{SOURCE_DIR} DIR", "Source tree with #{frontend.source_files.join(", ")}") { |v| arguments[:source_dir] = v }
        end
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
      parser.parse!(args)
      return show(parser) if help

      if ruby && !args.empty?
        raise OptionParser::InvalidArgument,
          "#{args.join(" ")}: name the frontend of the file: arpaka #{Plugins.names.join("|")} generate FILE"
      end
      arguments[:file] = args.shift unless arguments.key?(:file) || args.empty?
      raise OptionParser::InvalidArgument, args.join(" ") unless args.empty?

      check_input(frontend, arguments, ruby: ruby)
      raise OptionParser::MissingArgument, "--output" unless output

      write(File.expand_path(output), force: force) { Plugins.generate(frontend.name, **arguments) }
    end

    def banner(frontend)
      input = frontend.source_files.empty? ? "FILE" : "(FILE | #{SOURCE_DIR} DIR)"
      "Usage: arpaka #{frontend.name} generate #{input} --output FILE [options]"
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

    def write(output, force:)
      if !force && (File.exist?(output) || File.symlink?(output))
        raise Error, "Output already exists: #{output}; use --force to replace it"
      end

      source = yield
      Tempfile.create([".arpaka-", ".rb"], File.dirname(output)) do |file|
        file.write(source)
        file.flush
        file.chmod(0o644)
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
