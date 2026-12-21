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
    # Returns *input* rendered as Markdown in *theme*: a bundled theme name or the path of a JSON theme file.
    #
    # Raises `Gum::Error` when the theme cannot be read or decoded.
    def self.markdown(input : String, theme : String) : String
      styles = begin
        StyleConfig.load(theme)
      rescue e : Gum::Error
        raise Gum::Error.new("unable to render: #{e.message}")
      end
      Renderer.new(styles, 0).render(TreeBuilder.parse(input))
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
