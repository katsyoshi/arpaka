# frozen_string_literal: true

require "property/source_property_helper"

# Names whose first character is upper case, title case, lower case or has no
# case, where a constant, a local variable or a method can be written.
class NamePropertyTest < Test::Unit::TestCase
  include SourceProperties

  FIRSTS = Pbt.constant_from("a", "A", "_", "é", "É", "σ", "Σ", "ǅ", "ǈ", "ａ", "Ａ", "ⅰ", "Ⅰ", "あ", "ʰ", "İ", "ſ", "Ꭰ", "ꭰ")
  NAMES = Pbt.tuple(FIRSTS, Pbt.array(Pbt.constant_from("x", "X", "é", "É", "_", "1"), max: 2))
  # `%s` is a name and `%t` another one.
  USES = Pbt.constant_from(
    "%s", "%s = 1; %s", "%s += 1", "%s ||= 1", "%s, %t = 1", "%s 1", "%s -1", "%s()", "%s::B", "A::%s", "::%s = 1", "self::%s ||= 1",
    "class %s; end", "module %s; end", "class C < %s; end", "def %s; end", "def m(%s); end", "def m(%s:); end", "proc { |%s| %s }",
    "def m; %s = 1; end", "case 1; in %s then 1; end", "case 1; in %s(1) then 1; end", "1 => %s", "{%s: 1}", "x = {%s:}", "f(%s:)",
    "a.%s", "a.%s = 1", "a::%s()", ":%s", "for %s in a; end", "begin; rescue => %s; end", "/(?<%s>x)/ =~ y; %s",
    "/(?<%s>x)/ =~ y; %s -1", "defined?(%s)",
    # What follows in an interpolation depends on the variables that it assigns.
    '"#{/(?<%s>x)/ =~ y; %s -1}"', '"#{%r{(?<%s>x)} =~ y; %s -1}"', '"#{/(?\'%s\'x)/ =~ y; %s -1}"',
    '"#{/(?<%s>x)/ =~ y}#{%s -1}"', '"#{/(?<%s>x)/ =~ %s -1}"', '"#{/(?<%s>x)/; %s -1}"',
    '"#{/(?<%s>x)/ === y; %s -1}"', '"#{x + /(?<%s>x)/ =~ y; %s -1}"', '"#{%s -1}"', '"#{%s = 1; %s -1}"',
    '"#{f { /(?<%s>x)/ =~ y }; %s -1}"', '"#{f { |%s| %s -1 }}"', '"#{def m(%s) = %s -1}"', '"#{%s += 1; %s -1}"'
  )
  PROGRAMS = Pbt.tuple(Pbt.frequency([8, Pbt.constant("")], [1, Pbt.constant("# encoding: binary\n")]),
    Pbt.array(Pbt.tuple(USES, NAMES, NAMES), min: 1, max: 3))

  def self.render((magic, statements))
    magic + statements.map do |use, first, second|
      use.gsub("%s", first.join).gsub("%t", second.join)
    end.join("\n")
  end

  test "names are constants, local variables and methods as in Ruby" do
    assert_property("names", PROGRAMS, render: self.class.method(:render),
      shares: { accepted: 0.3, rejected: 0.05 }) { |source| compare_values(source) }
  end
end
