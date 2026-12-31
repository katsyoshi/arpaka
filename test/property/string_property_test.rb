# frozen_string_literal: true

require "property/source_property_helper"

class StringPropertyTest < Test::Unit::TestCase
  include SourceProperties

  # A line is its indentation, its parts and the newline in the source, which is
  # not the same as an escape for a newline.
  INDENTATION = Pbt.array(Pbt.frequency([3, Pbt.constant(" ")], [1, Pbt.constant("\t")]), max: 10).map(
    :join.to_proc, ->(text) { text.chars }
  )
  NEWLINE = Pbt.constant_from("\n", "\r\n")
  TEXT = Pbt.constant_from("a", "b c", " ", "\t", "é", "あ", "😀", "0", "TXT", "#")
  ESCAPES = Pbt.constant_from("\\n", "\\r", "\\t", "\\s", "\\\\", "\\\"", "\\'", "\\a", "\\q", "\\0", "\\101", "\\x41", "\\x9",
    "\\u3042", "\\u{41 1F600}", "\\C-a", "\\M-a", "\\M-\\C-a", "\\c?", "\\xE3\\x81\\x82", "\\あ", "\\ ", "\\\t", "\\#")
  # These end a literal early or are errors in most forms.
  UNUSUAL = Pbt.constant_from("\"", "'", "(", ")", "]", "|", "\\", "\r", "\\x", "\\u", "\\u12", "\\u{110000}", "\\u{41", "\\C-", "\\M",
    "\\xff", "\\u{}")
  PARTS = Pbt.array(Pbt.frequency([12, TEXT], [8, ESCAPES], [1, UNUSUAL]), max: 5)
  # A backslash before the newline joins lines.
  LINES = Pbt.array(Pbt.tuple(INDENTATION, PARTS, Pbt.frequency([6, Pbt.constant("")], [1, Pbt.constant("\\")]), NEWLINE), max: 5)

  QUOTES = Pbt.constant_from(*[
    ["\"", "\""], ["'", "'"], ["%q(", ")"], ["%Q(", ")"], ["%(", ")"], ["%q[", "]"], ["%Q{", "}"], ["%<", ">"], ["%q|", "|"], ["%Q!", "!"]
  ].map(&:freeze))
  QUOTED = Pbt.tuple(QUOTES, LINES, PARTS)

  HEREDOCS = Pbt.tuple(Pbt.constant_from("<<~", "<<-", "<<"), Pbt.constant_from("", "\"", "'"), NEWLINE, LINES, INDENTATION,
    Pbt.frequency([12, Pbt.constant("TXT")], [1, Pbt.constant_from("TXTa", "TXT ", "TX")]), Pbt.constant_from("\n", "\r\n", ""))
  # Only `<<-` and `<<~` allow indentation before the end.
  FLUSH_HEREDOCS = HEREDOCS.map(->((*start, _, name, last)) { [*start, "", name, last] }, ->(value) { value })

  def self.render_quoted(((first, last), lines, parts)) = [first, lines, parts, last].join

  def self.render_heredoc((operator, quote, newline, *rest)) = [operator, quote, "TXT", quote, newline, rest].join

  test "quoted strings have the same content as in Ruby" do
    assert_property("quoted strings", QUOTED, render: self.class.method(:render_quoted),
      shares: { accepted: 0.4, rejected: 0.05 }) { |source| compare_values(source) }
  end

  test "heredocs have the same content as in Ruby" do
    assert_property("heredocs", Pbt.one_of(HEREDOCS, FLUSH_HEREDOCS), render: self.class.method(:render_heredoc),
      shares: { accepted: 0.4, rejected: 0.05 }) { |source| compare_values(source) }
  end
end
