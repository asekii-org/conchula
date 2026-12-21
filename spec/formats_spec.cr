require "./spec_helper"

alias Language = Gum::Markdown::Language

describe "Gum::Markdown.detect" do
  {
    "# Title\n\ntext\n"                                        => Language::Markdown,
    "Title\n=====\n\ntext\n"                                   => Language::Markdown,
    "Title\n-----\n\n* a\n"                                    => Language::Markdown,
    "a\n\n~~~\ncode\n~~~\n"                                    => Language::Markdown,
    "Use `x` and :smile: here.\n"                              => Language::Markdown,
    "Title\n*****\n\ntext\n"                                   => Language::RestructuredText,
    "=====\nTitle\n=====\n\ntext\n"                            => Language::RestructuredText,
    "text\n\n.. note:: careful\n"                              => Language::RestructuredText,
    "See :ref:`thing`.\n"                                      => Language::RestructuredText,
    "Run this::\n\n  make\n"                                   => Language::RestructuredText,
    "News\n~~~~\n\n- item\n"                                   => Language::RestructuredText,
    ".TH LS 1\n.SH NAME\nls\n"                                 => Language::Man,
    ".\\\" comment\n.de Sp\n..\n.TH X 1\n"                     => Language::Man,
    ".Dd December 21, 2026\n.Dt X 1\n"                         => Language::Man,
    "= Guide\n\ntext\n"                                        => Language::AsciiDoc,
    ":toc:\n\n== Section\n"                                    => Language::AsciiDoc,
    "text\n\n[source,ruby]\n----\nx\n----\n"                   => Language::AsciiDoc,
    "# Title\n\n== not adoc\n"                                 => Language::Markdown,
    ".so man1/other.1\n"                                       => Language::Markdown,
    ":sparkles: Features\n\n## Added\n\n- **x**\n"             => Language::Markdown,
    ":tada: Released\n"                                        => Language::Markdown,
    ":toc: left\n\n# Not adoc\n"                               => Language::Markdown,
    "Run\n~~~\nmake\n~~~\n"                                    => Language::Markdown,
    "Title\n~~~~~\n\ntext\n\nMore\n~~~~\n\nend\n"              => Language::RestructuredText,
  }.each do |input, language|
    it "reads #{input.inspect} as #{language}" do
      Gum::Markdown.detect(input).should eq(language)
    end
  end

  it "reads input that is not UTF-8" do
    Gum::Markdown.detect("# hi \xff\n").should eq(Language::Markdown)
    Gum::Markdown.markdown("# hi \xff\n", "notty").should contain("hi")
  end
end

describe "Gum::Markdown.markdown" do
  Dir.glob("#{FIXTURES}/formats/sample.*").reject(&.ends_with?(".ans")).sort.each do |path|
    %w(notty dark).each do |theme|
      it "renders #{File.basename(path)} in #{theme}" do
        Gum::Markdown.markdown(File.read(path), theme).should eq(File.read("#{path}.#{theme}.ans"))
      end
    end
  end

  it "letters and numbers reStructuredText enumerations" do
    Gum::Markdown.enumerate(28, DocUtil::Enumerator::LowerAlpha).should eq("ab")
    Gum::Markdown.enumerate(1994, DocUtil::Enumerator::UpperRoman).should eq("MCMXCIV")
  end
end
