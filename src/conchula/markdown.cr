require "calamus/render"

module Conchula
  # Renders Markdown for the terminal in glamour's themes, as `conchula format` does.
  module Markdown
    alias Language = Calamus::Markdown::Language
    alias Node = Calamus::Markdown::Node
    alias StyleConfig = Calamus::Markdown::StyleConfig
    alias CodeFit = Calamus::Markdown::CodeFit
    alias Layout = Calamus::Markdown::Layout

    # Returns the markup language *input* reads as.
    def self.detect(input : String) : Language
      Calamus::Markdown.detect(input)
    end

    # Returns whether *input* reads as a document rather than as plain text or code.
    def self.document?(input : String) : Bool
      Calamus::Markdown.document?(input)
    end

    # Returns the document tree of *input*, parsed as the language `.detect` tells.
    def self.parse(input : String) : Node
      Calamus::Markdown.parse(input)
    end

    # Returns *input* rendered in *theme*: a bundled theme name or the path of a YAML or JSON theme file.
    #
    # *input* is read as Markdown unless `.detect` tells it is a man page, AsciiDoc or reStructuredText. A *width*
    # above 0 wraps the text to that many columns.
    #
    # Raises `Conchula::Error` when the theme cannot be read or decoded.
    def self.markdown(input : String, theme : String, width : Int32 = 0) : String
      Conchula.translate_errors { Calamus::Markdown.markdown(input, theme, width) }
    end

    # Returns the styles of *theme*: a bundled theme name or the path of a YAML or JSON theme file.
    #
    # Raises `Conchula::Error` when the theme cannot be read or decoded.
    def self.styles(theme : String) : StyleConfig
      Conchula.translate_errors { Calamus::Markdown.styles(theme) }
    end

    # Returns the theme `GLAMOUR_STYLE` names, `dark` by default.
    def self.code_theme : String
      Conchula.context["GLAMOUR_STYLE"]?.presence || "dark"
    end

    # Returns the theme `CONCHULA_FORMAT_THEME` names, `pink` by default.
    def self.document_theme : String
      Conchula.context["CONCHULA_FORMAT_THEME"]?.presence || "pink"
    end

    # Returns *input* highlighted as a code block in *language*, in *theme*.
    #
    # Raises `Conchula::Error` when that theme cannot be read or decoded.
    def self.code(input : String, language : String, theme : String = code_theme) : String
      Conchula.translate_errors { Calamus::Markdown.code(input, language, theme) }
    end

    # Returns *input* rendered as unstyled Markdown, 80 columns wide, with emoji shortcodes replaced.
    def self.emoji(input : String) : String
      Calamus::Markdown.emoji(input)
    end
  end

  # Runs the block and raises calamus's errors as `Error`. :nodoc:
  def self.translate_errors(&)
    yield
  rescue e : Calamus::Error
    raise Error.new(e.message)
  end
end
