require "calamus"

module Conchula
  CLI.declare Pager, "Scroll through a file", cli_only: %w[help.] do
    key_map
    styles("", {"border" => "rounded", "padding" => "0 1", "border-foreground" => "212"})
    arg("content", :string, "Display content to scroll", optional: true)
    flag("show-line-numbers", :bool, "Show line numbers", default: "true")
    styles("line-number.", {"foreground" => "237"})
    flag("soft-wrap", :bool, "Soft wrap lines", default: "true", negatable: true)
    flag("code-blocks", :string, "How code lines wider than the pager show while wrapping", default: "wrap",
      env: true, choices: %w(wrap cut scroll box))
    styles("match.", {"foreground" => "212", "bold" => "true"})
    styles("match-highlight.", {"foreground" => "235", "background" => "225", "bold" => "true"}, env: "CONCHULA_PAGER_MATCH_HIGH_")
    flag("timeout", :duration, "Timeout until command exits", default: "0s", env: true)
    styles("help.", {"foreground" => "241"})

    # Shows *content* in a full screen pager until the user quits.
    #
    # *content* is the text itself, never a path. Raises `Aborted` on ctrl+c and
    # `TimedOut` after *timeout*.
    #
    # ```
    # Conchula.pager(File.read("README.md"), soft_wrap: true)
    # ```
    def pager(content : String) : Nil
      Commands::Pager.show(content, settings, "pink")
    end
  end
end

module Conchula::Commands
  # `conchula pager`: moves through text with Kakoune's keys: selections, regex search and text objects on a buffer that
  # cannot change.
  #
  # A *content* argument naming a file shows that file, gunzipped when its name ends in `.gz`. Content that
  # reads as a document (`Markdown.document?`) starts rendered in the theme `CONCHULA_FORMAT_THEME` names (`pink` by
  # default), wrapped to the pager's width and rendered again when the width changes; `alt+r` switches between the
  # rendered and the raw view of any content, `ctrl+w` the wrapping, `alt+c` how code blocks show, and `f1` lists
  # every key.
  module Pager
    alias Model = Calamus::Pager::Model
    alias CodeMode = Calamus::Pager::CodeMode
    alias CommandSpec = Calamus::Pager::CommandSpec
    alias CommandError = Calamus::Pager::CommandError

    def self.run(v : CLI::Values) : Nil
      content = v.string("content")
      if content.empty?
        text = Stdin.read || raise Error.new("unable to read stdin")
        raise Error.new("provide some content to display") if text.empty?
        content = Calamus::Pager.drop_overstrikes(text)
      elsif text = file(content)
        content = Calamus::Pager.drop_overstrikes(text)
      end
      show(content, Settings.new(v), Markdown.document_theme)
    end

    # :nodoc:
    def self.show(content : String, settings : Settings, theme : String) : Nil
      style = settings.style
      viewport = Widgets::Viewport.new(style.height || 0, style.width || 0)
      viewport.style = style
      model = Model.new(viewport, content, renderer(content, theme), rendered: Markdown.document?(content),
        show_line_numbers: settings.show_line_numbers?, line_number_style: settings.line_number_style,
        soft_wrap: settings.soft_wrap?, match_style: settings.match_style,
        match_highlight_style: settings.match_highlight_style,
        code_mode: CodeMode.parse(settings.code_blocks))
      TUI::Program.new(model, timeout: settings.timeout, alt_screen: true, mouse: true, drag: true, hover: true).run
    end

    # Returns the text of the file *path* names, gunzipped when it ends in `.gz`, or nil when *path* names no
    # file.
    #
    # Raises `Error` when the file cannot be read.
    def self.file(path : String) : String?
      return nil if path.includes?('\n')
      Conchula.translate_errors { Calamus::Pager.file(Conchula.context.path(path).to_s) }
    end

    # Returns a renderer of *content* as a document at a given width, 0 for no wrapping, with its code laid out
    # as a given fit; it parses on first use.
    #
    # Raises `Error` when *theme*, by default the one `CONCHULA_FORMAT_THEME` names, cannot be read.
    def self.renderer(content : String, theme : String = Markdown.document_theme) : Proc(Int32, Markdown::CodeFit, Markdown::Layout)
      Conchula.translate_errors { Calamus::Pager.renderer(content, theme) }
    end
  end
end
