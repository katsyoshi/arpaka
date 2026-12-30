# frozen_string_literal: true

class String
  def patched_by_word_list = true
end

# A frontend outside Arpaka: its source trees have the files words and LICENSE.
module WordList
  def self.generate(class_name:, file: nil, source_dir: nil, case_mode: "keep")
    words = File.readlines(file || File.join(source_dir, "words"), chomp: true)
    raise Lrama::Ruby::Error, "No words" if words.empty?
    raise ArgumentError, "a bug" if words == ["bug"]

    words.map!(&:upcase) if case_mode == "upper"
    "#{class_name} = #{words.inspect}\n"
  end
end
