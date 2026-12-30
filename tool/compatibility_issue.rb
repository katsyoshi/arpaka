# frozen_string_literal: true

require "json"

# Describes the failed jobs of a compatibility run as the text of an issue.
module CompatibilityIssue
  JOB_PREFIX = "Ractor compatibility"
  FAILURES = %w[failure timed_out].freeze
  PASSED = %w[match accepted_mismatch].freeze
  MAX_FILES = 50

  module_function

  # Returns nil if no compatibility job failed.
  def text(jobs, reports, run_url)
    failed = jobs.select { |job| job["name"].start_with?(JOB_PREFIX) && FAILURES.include?(job["conclusion"]) }
    return if failed.empty?

    lines = ["[The compatibility run](#{run_url}) failed.", "", "| Job | Failed steps |", "| --- | --- |"]
    failed.each do |job|
      steps = (job["steps"] || []).select { |step| FAILURES.include?(step["conclusion"]) }
      lines << "| [#{job["name"]}](#{job["html_url"]}) | #{steps.map { |step| step["name"] }.join(", ")} |"
    end
    files = failed_files(reports)
    unless files.empty?
      lines.push("", "#{files.length} files do not match:", "")
      files.first(MAX_FILES).each do |(name, status, reason), found|
        lines << "- #{code(name)}: #{status}#{", #{code(reason)}" if reason} (#{found.uniq.join(", ")})"
      end
      lines << "- and #{files.length - MAX_FILES} more in the reports of the run" if files.length > MAX_FILES
    end
    lines.join("\n") + "\n"
  end

  # Groups the files that fail in the same way. Reports are
  # `DIRECTORY/ARTIFACT/MODE-report.jsonl`.
  def failed_files(directory)
    files = Hash.new { |hash, key| hash[key] = [] }
    Dir[File.join(directory, "*", "*-report.jsonl")].sort.each do |path|
      source = "#{File.basename(File.dirname(path)).delete_prefix("compatibility-reports-")} #{File.basename(path, "-report.jsonl")}"
      File.foreach(path, encoding: Encoding::UTF_8) do |line|
        record = JSON.parse(line, max_nesting: false)
        next if record["type"] != "file" || PASSED.include?(record["status"])

        # Ractors load the frontend into an anonymous module.
        reason = record.dig("outcomes", "arpaka", "reason")&.gsub(/#<Module:0x\h+>::/, "")
        files[["#{record["corpus"]}/#{record["path"]}", record["status"], reason]] << source
      end
    rescue JSON::ParserError
      # A job that was stopped can leave an incomplete line.
      next
    end
    files.to_a
  end

  # Text from other repositories must not become a mention or a link.
  def code(text)
    "`#{text.gsub(/[`\s]+/, " ").strip[0, 200]}`"
  end
end

if $PROGRAM_NAME == __FILE__
  jobs, reports, run_url = ARGV
  print CompatibilityIssue.text(JSON.parse(File.read(jobs)).fetch("jobs"), reports, run_url)
end
