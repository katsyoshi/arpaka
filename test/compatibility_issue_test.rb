# frozen_string_literal: true

require "test/unit"
require "tmpdir"
require "fileutils"
require_relative "../tool/compatibility_issue"

class CompatibilityIssueTest < Test::Unit::TestCase
  RUN = "https://example.com/run"

  def job(ruby, conclusion, name: "Ractor compatibility (Ruby #{ruby})")
    { "name" => name, "conclusion" => conclusion, "html_url" => "https://example.com/#{ruby}",
      "steps" => [{ "name" => "Set up Ruby", "conclusion" => "success" },
        { "name" => "Run Thread compatibility check", "conclusion" => conclusion }] }
  end

  def with_reports(reports)
    Dir.mktmpdir do |directory|
      reports.each do |name, records|
        path = File.join(directory, name)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, records.map { |record| record.is_a?(String) ? record : "#{JSON.generate(record)}\n" }.join)
      end
      yield directory
    end
  end

  def record(path, status, reason = nil)
    { "type" => "file", "corpus" => "rails", "path" => path, "status" => status,
      "outcomes" => { "arpaka" => { "reason" => reason }.compact } }
  end

  test "nothing is reported unless a compatibility job fails" do
    jobs = [job("4.0", "success"), job("4.1", "skipped"), job("4.0", "failure", name: "Ruby 4.0")]
    with_reports({}) { |directory| assert_nil(CompatibilityIssue.text(jobs, directory, RUN)) }
  end

  test "files that fail in the same way are listed once" do
    failure = record("a.rb", "parse_failure", "Unexpected `:`\n@someone")
    ractor_failure = record("a.rb", "parse_failure", "#<Module:0x00ff>::Unexpected `:`\n@someone")
    reports = {
      "compatibility-reports-ruby-4.0/thread-report.jsonl" => [failure, record("b.rb", "match"), { "type" => "summary" }],
      "compatibility-reports-ruby-4.0/ractor-report.jsonl" => [ractor_failure, record("c.rb", "mismatch")]
    }
    with_reports(reports) do |directory|
      assert_equal(<<~TEXT, CompatibilityIssue.text([job("4.0", "failure"), job("4.1", "success")], directory, RUN))
        [The compatibility run](#{RUN}) failed.

        | Job | Failed steps |
        | --- | --- |
        | [Ractor compatibility (Ruby 4.0)](https://example.com/4.0) | Run Thread compatibility check |

        2 files do not match:

        - `rails/a.rb`: parse_failure, `Unexpected : @someone` (ruby-4.0 ractor, ruby-4.0 thread)
        - `rails/c.rb`: mismatch (ruby-4.0 ractor)
      TEXT
    end
  end

  test "a job without a complete report is still reported" do
    with_reports("compatibility-reports-ruby-head/thread-report.jsonl" => ["{\"type\":\"fi"]) do |directory|
      text = CompatibilityIssue.text([job("head", "timed_out")], directory, RUN)
      assert_include(text, "Ruby head")
      assert_not_include(text, "do not match")
    end
  end

  test "a long list is cut" do
    records = Array.new(60) { |index| record("#{index}.rb", "mismatch") }
    with_reports("compatibility-reports-ruby-4.1/thread-report.jsonl" => records) do |directory|
      text = CompatibilityIssue.text([job("4.1", "failure")], directory, RUN)
      assert_equal(50, text.scan(/^- `/).length)
      assert_include(text, "- and 10 more")
    end
  end
end
