require "./markdown/go_json"
require "./markdown/style_config"
require "./markdown/emojis"
require "./markdown/writers"
require "./markdown/highlight"
require "./markdown/tree"
require "./markdown/renderer"

module Gum
  # Renders Markdown for the terminal in glamour's themes, as `gum format` does.
  module Markdown
    # A markup language `format` tells from its input.
    enum Language
      Markdown
      RestructuredText
      Man
      AsciiDoc
    end

    ROFF_START     = /(?m)\A(?:[ \t]*\n)*[.'][ \t]*(?:\\"|[A-Za-z]{1,3}(?:[ \t]|$))/
    MAN_TITLE      = /(?m)^[.'][ \t]*(?:TH|Dd)(?:[ \t]|$)/
    ADOC_TITLE     = /\A(?:\/\/.*\n|[ \t]*\n)*= \S/
    ADOC_ATTRIBUTE = /\A(?:\/\/.*\n|[ \t]*\n)*:([A-Za-z0-9_][\w-]*):(?:[ \t]|\n|\z)/
    ADOC_BLOCK     = /(?m)^\[(?:source|listing|literal|quote|verse|NOTE|TIP|IMPORTANT|CAUTION|WARNING)(?:[,#.%\]])/
    ADOC_SECTION   = /(?m)^={2,6} \S/
    RST_EXPLICIT   = /(?m)^\.\. (?:[A-Za-z][\w:-]*::|_[^:\n]+:|\[[^\]\n]+\]|\|[^|\n]+\|)/
    RST_ROLE       = /(?m)(?:^|[\s(]):[a-z][\w.+-]*:`[^`\n]+`/
    RST_LINK       = /`[^`\n]+ <[^<>\n]+>`__?/
    MD_HEADING     = /(?m)^ {0,3}\#{1,6}(?:[ \t]|$)/
    RST_LITERAL    = /(?m)::\n(?:[ \t]*\n)+[ \t]+\S/
    MD_FENCE       = /(?m)^ {0,3}```/
    ADORNMENT_CHAR = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"

    # Returns the markup language of *input*: a man or mdoc page (roff requests from the start, a `.TH` or `.Dd`
    # among them), AsciiDoc (a leading attribute that is no emoji shortcode counts) or reStructuredText when it shows a
    # construct Markdown has no use for, else Markdown.
    def self.detect(input : String) : Language
      input = input.scrub unless input.valid_encoding?
      return Language::Man if input.matches?(ROFF_START) && input.matches?(MAN_TITLE)
      markdown = input.matches?(MD_HEADING) || input.matches?(MD_FENCE)
      return Language::AsciiDoc if input.matches?(ADOC_TITLE)
      unless markdown
        attribute = input.match(ADOC_ATTRIBUTE)
        return Language::AsciiDoc if attribute && !Emojis.lookup(attribute[1])
        return Language::AsciiDoc if input.matches?(ADOC_BLOCK) || input.matches?(ADOC_SECTION)
      end
      return Language::RestructuredText if input.matches?(RST_EXPLICIT)
      if !markdown && (input.matches?(RST_ROLE) || input.matches?(RST_LINK) || input.matches?(RST_LITERAL) || rst_title?(input))
        return Language::RestructuredText
      end
      Language::Markdown
    end

    # Returns whether *input* has a section title Markdown cannot write: underlined with a character other than
    # `=` and `-`, or over- and underlined.
    private def self.rst_title?(input : String) : Bool
      lines = input.lines.map(&.rstrip)
      fence = nil
      lines.each_with_index do |line, i|
        # A `~~~` line with code right after it opens a Markdown fence; skip to the line that closes it.
        if f = fence
          fence = nil if line.starts_with?(f)
          next
        end
        if line.starts_with?("~~~") && line.each_char.all?('~') && !lines[i + 1]?.to_s.blank?
          fence = line
          next
        end
        next unless adornment?(line)
        title = lines[i - 1]? if i > 0
        if title && !title.strip.empty? && !adornment?(title) && line.size >= Ansi.width(title.strip) &&
           (!line[0].in?('=', '-') || (i >= 2 && lines[i - 2] == line))
          return true
        end
      end
      false
    end

    private def self.adornment?(line : String) : Bool
      line.size >= 3 && ADORNMENT_CHAR.includes?(line[0]) && line.each_char.all?(line[0])
    end

    # Returns the document tree of *input*, parsed as the language `.detect` tells.
    def self.parse(input : String) : Node
      input = input.scrub unless input.valid_encoding?
      root = Node.new(:document)
      case detect(input)
      in .markdown?          then return TreeBuilder.parse(input)
      in .restructured_text? then DocUtil::RestructuredText::Parser.new(RestructuredTextBuilder.new, root).feed(input + "\n")
      in .man?               then DocUtil::Man::Parser.new(ManBuilder.new, root).feed(input + "\n")
      in .ascii_doc?          then DocUtil::AsciiDoc::Parser.new(AsciiDocBuilder.new, root).feed(input + "\n")
      end
      root
    end

    # Returns *input* rendered in *theme*: a bundled theme name or the path of a JSON theme file.
    #
    # *input* is read as Markdown unless `.detect` tells it is a man page, AsciiDoc or reStructuredText.
    #
    # Raises `Gum::Error` when the theme cannot be read or decoded.
    def self.markdown(input : String, theme : String) : String
      styles = begin
        StyleConfig.load(theme)
      rescue e : Gum::Error
        raise Gum::Error.new("unable to render: #{e.message}")
      end
      Renderer.new(styles, 0).render(parse(input))
    end

    # Returns *input* highlighted as a code block in *language*, in the theme `GLAMOUR_STYLE` names (`dark` by
    # default).
    #
    # Raises `Gum::Error` when that theme cannot be read or decoded.
    def self.code(input : String, language : String) : String
      theme = ENV["GLAMOUR_STYLE"]?.presence || "dark"
      styles = begin
        StyleConfig.load(theme)
      rescue e : Gum::Error
        raise Gum::Error.new("unable to create renderer: #{e.message}")
      end
      Renderer.new(styles, 0).render(TreeBuilder.parse("```#{language}\n#{input}\n```"))
    end

    # Returns *input* rendered as unstyled Markdown, 80 columns wide, with emoji shortcodes replaced.
    def self.emoji(input : String) : String
      Renderer.new(StyleConfig.new, 80, emoji: true).render(TreeBuilder.parse(input))
    end
  end
end
