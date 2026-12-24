require "compress/gzip"
require "calamus"
require "./pager/keymap"
require "./pager/screen"
require "./pager/commands"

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
    def self.run(v : CLI::Values) : Nil
      content = v.string("content")
      if content.empty?
        text = Stdin.read || raise Error.new("unable to read stdin")
        raise Error.new("provide some content to display") if text.empty?
        content = text.gsub(/.\x08/, "")
      elsif text = file(content)
        content = text.gsub(/.\x08/, "")
      end
      style = v.style
      viewport = Widgets::Viewport.new(style.height || 0, style.width || 0)
      viewport.style = style
      model = Model.new(viewport, content, renderer(content), rendered: Markdown.document?(content),
        show_line_numbers: v.bool("show-line-numbers"), line_number_style: v.style("line-number."),
        soft_wrap: v.bool("soft-wrap"), match_style: v.style("match."),
        match_highlight_style: v.style("match-highlight."),
        code_mode: CodeMode.parse(v.string("code-blocks")))
      TUI::Program.new(model, timeout: v.duration("timeout"), alt_screen: true, mouse: true, drag: true).run
    end

    # Returns the text of the file *path* names, gunzipped when it ends in `.gz`, or nil when *path* names no
    # file.
    #
    # Raises `Error` when the file cannot be read.
    def self.file(path : String) : String?
      return nil if path.includes?('\n') || !File.file?(path = Conchula.context.path(path))
      text = File.open(path) do |f|
        path.ends_with?(".gz") ? Compress::Gzip::Reader.open(f, &.gets_to_end) : f.gets_to_end
      end
      text.valid_encoding? ? text : text.scrub
    rescue e : File::Error
      raise Error.new("unable to read #{path}: #{e.os_error.try(&.message.try(&.downcase)) || e.message}")
    rescue e : IO::Error | Compress::Gzip::Error
      raise Error.new("unable to read #{path}: #{path.ends_with?(".gz") ? "invalid gzip data" : e.message}")
    end

    # Returns a renderer of *content* as a document at a given width, 0 for no wrapping, with its code laid out
    # as a given fit; it parses on first use.
    #
    # Raises `Error` when the theme `CONCHULA_FORMAT_THEME` names cannot be read.
    def self.renderer(content : String) : Proc(Int32, Markdown::CodeFit, Markdown::Layout)
      styles = Markdown.styles(Conchula.context["CONCHULA_FORMAT_THEME"]?.presence || "pink")
      root : Markdown::Node? = nil
      ->(width : Int32, fit : Markdown::CodeFit) do
        tree = root
        unless tree
          tree = Markdown.parse(content)
          root = tree
        end
        layout = Markdown::Renderer.new(styles, width, fit: fit).layout(tree)
        Markdown::Layout.new(layout.text.rstrip('\n'), layout.blocks)
      end
    end

    # Returns *base* with *box* drawn over its middle, in a screen *width* by *height* cells; rows of *box*
    # past *height* are cut.
    def self.overlay(base : String, box : String, width : Int32, height : Int32) : String
      lines = base.split('\n')
      pane = box.split('\n')
      pane = pane.first(height) if height > 0
      box_width = pane.max_of? { |l| Ansi.width(l) } || 0
      x = Math.max(0, (width - box_width) // 2)
      y = Math.max(0, (Math.max(height, lines.size) - pane.size) // 2)
      pane.each_with_index do |row, i|
        n = y + i
        while lines.size <= n
          lines << ""
        end
        line = lines[n]
        left = Ansi.truncate(line, x)
        left += " " * (x - Ansi.width(left))
        right = Ansi.width(line) > x + box_width ? Ansi.truncate_left(line, x + box_width) : ""
        lines[n] = left + "\e[m" + row + " " * (box_width - Ansi.width(row)) + "\e[m" + right
      end
      lines.join('\n')
    end

    # Returns *columns* of rows side by side, *gap* columns apart.
    def self.side_by_side(columns : Array(Array(String)), gap : Int32 = 3) : String
      widths = columns.map { |rows| rows.max_of? { |r| Ansi.width(r) } || 0 }
      height = columns.max_of?(&.size) || 0
      String.build do |io|
        height.times do |i|
          io << '\n' if i > 0
          row = String.build do |line|
            columns.each_with_index do |rows, c|
              cell = rows[i]? || ""
              line << " " * gap if c > 0
              line << cell << " " * (widths[c] - Ansi.width(cell))
            end
          end
          io << row.rstrip
        end
      end
    end

    # The content in a read-only calamus buffer, one buffer line per row the pager shows, driven by Kakoune's
    # keys and the mouse.
    class Model < TUI::Model
      @focused = true
      CONFIRM  = Widgets::Binding.new(%w(enter), "enter", "confirm")
      CANCEL   = Widgets::Binding.new(%w(ctrl+c ctrl+d esc), "esc", "cancel")
      COMPLETE = Widgets::Binding.new(%w(tab), "tab", "complete")
      ABORT    = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "abort")
      CLOSE    = Widgets::Binding.new(%w(f1 q esc), "f1", "close")
      # The keys that scroll the help pane.
      HELP_DOWN = Widgets::Binding.new(%w(j down ctrl+e), "j", "down")
      HELP_UP   = Widgets::Binding.new(%w(k up ctrl+y), "k", "up")
      HELP_PAGE = Widgets::Binding.new(%w(pgdown ctrl+d ctrl+f space), "pgdn", "page down")
      HELP_BACK = Widgets::Binding.new(%w(pgup ctrl+u ctrl+b), "pgup", "page up")

      # The keys the footer lists.
      FOOTER = [
        Widgets::Binding.new(%w(h), "hjkl", "move"),
        Widgets::Binding.new(%w(/), "/", "search"),
        Widgets::Binding.new(%w(n), "n", "next"),
        Widgets::Binding.new(%w(y), "y", "copy"),
        Widgets::Binding.new(%w(f1), "f1", "help"),
        Widgets::Binding.new(%w(q), "q", "quit"),
      ]

      # What each prompt shows before the typed text.
      PROMPTS = {
        Command::Prompt          => ":",
        Command::SearchForward   => "/",
        Command::SearchBackward  => "search back: ",
        Command::ExtendForward   => "?",
        Command::ExtendBackward  => "extend back: ",
        Command::SelectMatches   => "select: ",
        Command::SplitMatches    => "split: ",
        Command::KeepMatching    => "keep: ",
        Command::KeepNotMatching => "drop: ",
      }

      # What a key can run into that the footer reports instead.
      alias Failure = Calamus::ActionError | Calamus::NoSelectionsError | Calamus::PatternError |
                      Calamus::ReadOnlyError | Calamus::RegisterError

      # The width of the line number gutter, `"     │ "`.
      GUTTER = 7

      @help = Widgets::Help.new
      @input = Widgets::TextInput.new
      # The command whose prompt is open, with the count typed before it.
      @prompt : Command? = nil
      @prompt_count = 0
      # The key that waits for a character, with the count typed before it.
      @pending : CharAct | Command | Nil = nil
      @pending_count = 0
      @count = 0
      @message : String? = nil
      @show_help = false
      # The first row of the help pane in view.
      @help_top = 0
      @term_width = 0
      @term_height = 0
      @buffers = 0
      @editor = Calamus::Editor.new
      @view : Calamus::View
      # Each buffer line as drawn and as text, the content line it comes from, and for a code line its layout and
      # block.
      @styled = [] of String
      @plain = [] of String
      @row_lines = [] of Int32
      @line_code = [] of Markdown::CodeLine?
      # The columns of each buffer line that a code block's indent takes, which `y` leaves out.
      @line_prefix = [] of Int32
      @line_block = [] of Int32
      @blocks = [] of Markdown::CodeBlock
      # How far each code block scrolls sideways and, boxed, down.
      @shifts = [] of Int32
      @tops = [] of Int32
      @longest = 0
      # The screen rows, the screen row of each buffer line (-1 when a box hides it), the first row in view and
      # how far the text scrolls sideways with wrapping off.
      @screen = [] of ScreenRow
      @screen_of_line = [] of Int32
      @top = 0
      @x = 0
      # The buffer lines a fold spans, the first of them its box shows, and the fold of each buffer line.
      @fold_rows = [] of {Int32, Int32}
      @fold_tops = [] of Int32
      @line_fold = [] of Int32

      # Keys handled before the pager's own, by key name; each gets the count typed before it.
      property extra_keys = {} of String => Proc(Int32, TUI::Cmd?)
      # Text objects added to those after `alt+i` and `alt+a`, by the character that names them; each gets whether
      # the object is inner and returns the content lines to select, or nil for none.
      property extra_objects = {} of Char => Proc(Bool, Range(Int32, Int32)?)
      # Sections the help pane lists after the pager's own: a title, then key and description pairs.
      property extra_help = [] of {String, Array({String, String})}
      # The commands the `:` prompt runs; others can add theirs or replace the pager's.
      getter commands = CommandTable.new
      # The keys the footer lists.
      property footer_keys : Array(Widgets::Binding) = FOOTER
      # Ranges of content lines, from 0, that show in a box of at most `#fold_height` rows scrolling with the
      # cursor; a change shows with the next `#content=`.
      property folds = [] of Range(Int32, Int32)
      # The most rows the box of a fold shows; 0 for half the view.
      property fold_height = 0

      # *render* returns *source* rendered as a document for a width and code fit; the pager starts *rendered* or
      # raw.
      def initialize(@viewport : Widgets::Viewport, @source : String,
                     @render : Proc(Int32, Markdown::CodeFit, Markdown::Layout), *, @rendered : Bool,
                     @show_line_numbers : Bool, @line_number_style : Style, @soft_wrap : Bool, @match_style : Style,
                     @match_highlight_style : Style, @code_mode : CodeMode = CodeMode::Wrap)
        @view = @editor.open_view(@editor.buffers.create("pager0", "", read_only: true, undo_enabled: false))
        add_commands
      end

      def init : TUI::Cmd?
        nil
      end

      # Replaces the content with raw *text*. A cursor on the last line moves to the new last line, so the view
      # follows text that grows.
      def content=(text : String) : Nil
        tail = @plain.empty? || cursor.line.to_i >= @plain.size - 1
        relayout do
          @source = text
          @rendered = false
        end
        return unless tail && !@plain.empty?
        guard { select_only(Calamus::Selection.new(Calamus::Coord.new(@plain.size - 1))) }
        follow
      end

      # Shows *text* in the footer until the next key.
      def message=(text : String?) : Nil
        @message = text
      end

      # Returns the content line of the main cursor, from 0.
      def content_line : Int32
        @row_lines[cursor.line.to_i]? || 0
      end

      # Moves the cursor to the start of content line *line*, from 0, and brings it into view.
      def goto_content(line : Int32) : Nil
        return if @plain.empty?
        guard { select_only(Calamus::Selection.new(Calamus::Coord.new(row_of(line + 1)))) }
        follow
      end

      # Selects the content lines *lines*, from 0, without the last line break.
      def select_content(lines : Range(Int32, Int32)) : Nil
        return if @plain.empty?
        first = row_of(lines.begin + 1)
        last = Math.max(last_row_of(lines.end), first)
        text = @plain[last]
        column = text.empty? ? 0 : text.bytesize - text[-1].bytesize
        guard { select_only(Calamus::Selection.new(Calamus::Coord.new(first), Calamus::Coord.new(last, column))) }
        follow
      end

      # Returns the content line row *y* of the pane shows, or nil for none.
      def content_line_at(y : Int32) : Int32?
        row = row_at(y) || return nil
        row.line >= 0 ? @row_lines[row.line]? : nil
      end

      # Returns the text of each selection, in buffer order.
      def selected : Array(String)
        @view.selections.contents
      end

      # Returns the text `y` copies: each selection's content lines, without the breaks wrapping added or the
      # indent of code blocks, joined by newlines.
      def copied : String
        @view.selections.map { |sel| content_of(sel) }.join('\n')
      end

      private def content_of(sel : Calamus::Selection) : String
        min, max = sel.min, sel.max
        last = max.line.to_i
        # A selection that takes a row's line break takes the rows wrapping continues that line on.
        if max.column.to_i >= @plain[last].bytesize
          while @row_lines[last + 1]? == @row_lines[last]
            last += 1
          end
        end
        String.build do |io|
          (min.line.to_i..last).each do |line|
            plain = @plain[line]
            from = line == min.line.to_i ? min.column.to_i : 0
            from = Math.max(from, Pager.byte_at(plain, @line_prefix[line])) if @line_prefix[line] > 0
            to = line == max.line.to_i && line == last ? max.column.to_i + char_size(plain, max.column.to_i) : plain.bytesize + 1
            stop = Math.min(to, plain.bytesize)
            io << plain.byte_slice(from, stop - from) if stop > from
            io << '\n' if to > plain.bytesize && @row_lines[line + 1]? != @row_lines[line]
          end
        end
      end

      private def char_size(line : String, byte : Int32) : Int32
        byte < line.bytesize ? line.byte_slice(byte)[0].bytesize : 1
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when TUI::ResizeMsg
          @term_width, @term_height = msg.width, msg.height
          relayout { }
          nil
        when TUI::KeyMsg
          handle_key(msg)
        when TUI::MouseMsg
          handle_mouse(msg) unless @show_help || @prompt
          nil
        else
          @input.update(msg)
        end
      end

      # Hides the cursors while another pane has the focus; selections stay shown.
      def focused=(value : Bool) : Nil
        @focused = value
      end

      def view : String
        @viewport.content = visible_rows.join('\n')
        base = @viewport.render + "\n" + footer
        @show_help ? Pager.overlay(base, help_pane, @term_width, @term_height) : base
      end

      private def footer : String
        if prompt = @prompt
          line = " " + @input.view
          return line unless prompt.prompt?
          hint = Style.new.faint.render(@commands.hint(@input.value))
          return Ansi.truncate(line + "   " + hint, Math.max(@term_width, 0))
        end
        if message = @message
          return " " + @match_style.render(message)
        end
        hint = @count > 0 ? " #{@count}" : ""
        hint = " #{@pending_count > 0 ? @pending_count : ""}…" if @pending
        @help.short_view(@footer_keys) + hint
      end

      # Returns the pane listing every key in as many columns as fit the screen, from row `@help_top`, with the
      # wrap, view and code states.
      private def help_pane : String
        key_style = Style.new.foreground("212")
        text_style = Style.new.foreground("250")
        title_style = Style.new.bold
        own = SECTIONS.map do |(title, entries)|
          {title, entries.reject(&.label.empty?).map { |e| {e.label, help_text(e)} }}
        end
        section = ->(title : String, pairs : Array({String, String})) do
          width = pairs.max_of? { |(label, _)| Ansi.width(label) } || 0
          [title_style.render(title)] + pairs.map do |(label, help)|
            key_style.render(label.ljust(width)) + "  " + text_style.render(help)
          end
        end
        sections = (own + @extra_help).map { |(title, pairs)| section.call(title, pairs) }
        frame = Style.new.border(Border::ROUNDED).border_foreground("212").padding(0, 2)
        widest = sections.max_of { |rows| rows.max_of { |r| Ansi.width(r) } }
        fit = (@term_width - frame.horizontal_frame_size + 3) // (widest + 3)
        count = fit.clamp(1, sections.size)
        total = sections.sum(&.size) + sections.size - 1
        columns = [[] of String]
        sections.each do |rows|
          column = columns.last
          if !column.empty? && columns.size < count && column.size + rows.size > total // count
            columns << rows.dup
          else
            column << "" unless column.empty?
            column.concat(rows)
          end
        end
        # The commands go below the keys, full width, so their long usages leave the key columns packed.
        lines = Pager.side_by_side(columns).split('\n') + [""] + section.call("Commands (:)", @commands.help_rows)
        room = Math.max(@term_height - 1 - frame.vertical_frame_size, 1)
        @help_top = @help_top.clamp(0, Math.max(lines.size - room, 0))
        shown = lines[@help_top, room]
        shown[-1] = Style.new.faint.render("↓ j/k scroll") if @help_top + room < lines.size
        # Every line padded to the widest of all, so the frame keeps its size while it scrolls.
        full = lines.max_of { |l| Ansi.width(l) }
        frame.render(shown.join('\n') { |l| l + " " * Math.max(full - Ansi.width(l), 0) })
      end

      private def help_text(entry : Entry) : String
        case entry.effect
        when Command::Wrap     then "#{entry.help} (#{@soft_wrap ? "on" : "off"})"
        when Command::Raw      then "#{entry.help} (#{@rendered ? "rendered" : "raw"})"
        when Command::CodeMode then "#{entry.help} (#{@code_mode.to_s.downcase})"
        else                        entry.help
        end
      end

      private def handle_key(msg : TUI::KeyMsg) : TUI::Cmd?
        if @show_help
          case msg
          when ABORT     then return TUI::INTERRUPT
          when CLOSE     then @show_help = false
          when HELP_DOWN then @help_top += 1
          when HELP_UP   then @help_top -= 1
          when HELP_PAGE then @help_top += page // 2
          when HELP_BACK then @help_top -= page // 2
          end
          return nil
        end
        return handle_prompt(msg) if @prompt
        @message = nil
        key = msg.key
        if pending = @pending
          @pending = nil
          c = key.char?
          return c ? finish_pending(pending, @pending_count, c) : nil
        end
        if (c = key.char?) && c.ascii_number? && (@count > 0 || c != '0')
          @count = @count * 10 + c.to_i
          return nil
        end
        count, @count = @count, 0
        if extra = @extra_keys[key.to_s]?
          return extra.call(count)
        end
        effect = KEYS[key.to_s]? || return nil
        case effect
        in Command
          command(effect, count)
        in CharAct
          wait(effect, count)
        in Act
          run(effect.call(count))
          nil
        end
      end

      private def wait(effect : CharAct | Command, count : Int32) : Nil
        @pending = effect
        @pending_count = count
      end

      private def finish_pending(pending : CharAct | Command, count : Int32, c : Char) : TUI::Cmd?
        case pending
        in Command
          if pending.view?
            view_motion(VIEW[c]? || return nil)
          elsif target = GOTO[c]?
            run(Calamus::Actions::Goto.new(target, pending.goto_extend?))
          end
        in CharAct
          inner = pending == KEYS["alt+i"]?
          if (object = @extra_objects[c]?) && (inner || pending == KEYS["alt+a"]?)
            object.call(inner).try { |lines| select_content(lines) }
            return nil
          end
          pending.call(count, c).try { |action| run(action) }
        end
        nil
      end

      private def command(cmd : Command, count : Int32) : TUI::Cmd?
        case cmd
        when .quit?  then return TUI::QUIT
        when .abort? then return TUI::INTERRUPT
        when .help?
          @show_help = true
          @help_top = 0
        when .wrap? then relayout { @soft_wrap = !@soft_wrap }
        when .raw?  then relayout { @rendered = !@rendered }
        when .code_mode?
          relayout { @code_mode = @code_mode.succ }
          @message = "code blocks: #{@code_mode.to_s.downcase}"
        when .yank?      then return yank
        when .page_down? then scroll(page * Math.max(count, 1))
        when .page_up?   then scroll(-page * Math.max(count, 1))
        when .half_down? then scroll(page // 2 * Math.max(count, 1))
        when .half_up?   then scroll(-(page // 2) * Math.max(count, 1))
        when .line_down? then scroll(Math.max(count, 1))
        when .line_up?   then scroll(-Math.max(count, 1))
        when .view?      then wait(cmd, count)
        when .goto?, .goto_extend?
          if count > 0
            run(Calamus::Actions::GotoLine.new(row_of(count), cmd.goto_extend?))
          else
            wait(cmd, count)
          end
        else
          open_prompt(cmd, count)
        end
        nil
      end

      private def open_prompt(cmd : Command, count : Int32) : Nil
        @input = Widgets::TextInput.new
        @input.prompt = PROMPTS[cmd]? || ":"
        @input.prompt_style = Style.new.foreground("240")
        @input.focus
        @prompt = cmd
        @prompt_count = count
      end

      private def handle_prompt(msg : TUI::KeyMsg) : TUI::Cmd?
        case msg
        when CONFIRM
          cmd = @prompt
          @prompt = nil
          return finish_prompt(cmd, @input.value, @prompt_count) if cmd
        when CANCEL
          @prompt = nil
        when COMPLETE
          if @prompt.try(&.prompt?)
            @input.value = @commands.complete(@input.value)
            @input.pos = @input.value.size
          end
        else
          return @input.update(msg)
        end
        nil
      end

      private def finish_prompt(cmd : Command, value : String, count : Int32) : TUI::Cmd?
        return execute(value) if cmd.prompt?
        guard do
          pattern = value.empty? ? nil : Calamus::Pattern.new(value)
          n = Math.max(count, 1)
          action = case cmd
                   when .search_backward?   then Calamus::Actions::Search.new(pattern, backward: true, count: n)
                   when .extend_forward?    then Calamus::Actions::Search.new(pattern, extend: true, count: n)
                   when .extend_backward?   then Calamus::Actions::Search.new(pattern, backward: true, extend: true, count: n)
                   when .select_matches?    then Calamus::Actions::SelectMatches.new(pattern)
                   when .split_matches?     then Calamus::Actions::SplitMatches.new(pattern)
                   when .keep_matching?     then Calamus::Actions::KeepMatching.new(pattern)
                   when .keep_not_matching? then Calamus::Actions::KeepMatching.new(pattern, invert: true)
                   else                          Calamus::Actions::Search.new(pattern, count: n)
                   end
          @view.run(action)
        end
        follow
        nil
      end

      # Runs the command *line*, reporting what goes wrong in the footer.
      private def execute(line : String) : TUI::Cmd?
        @commands.run(line)
      rescue e : CommandError
        @message = e.message
        nil
      end

      # Adds the pager's own commands: `quit`, `wrap`, `raw`, `code`, `help`, and a line number to go to.
      private def add_commands : Nil
        @commands << CommandSpec.new("quit", "", "quit", ->(_args : Array(String)) : TUI::Cmd? { TUI::QUIT },
          aliases: %w(q))
        @commands << CommandSpec.new("wrap", "", "toggle soft wrapping", ->(_args : Array(String)) : TUI::Cmd? {
          command(Command::Wrap, 0)
        })
        @commands << CommandSpec.new("raw", "", "toggle the rendered view", ->(_args : Array(String)) : TUI::Cmd? {
          command(Command::Raw, 0)
        })
        modes = CodeMode.values.map(&.to_s.downcase)
        @commands << CommandSpec.new("code", "[#{modes.join('|')}]", "show code blocks so, or the next way",
          ->(args : Array(String)) : TUI::Cmd? {
            if arg = args.first?
              mode = CodeMode.parse?(arg) || raise CommandError.new("unknown code block mode: #{arg}")
              relayout { @code_mode = mode }
              @message = "code blocks: #{arg.downcase}"
              nil
            else
              command(Command::CodeMode, 0)
            end
          }, choices: modes)
        @commands << CommandSpec.new("help", "", "show every key and command", ->(_args : Array(String)) : TUI::Cmd? {
          command(Command::Help, 0)
        })
        @commands.fallback = ->(name : String, _args : Array(String)) : TUI::Cmd? {
          n = name.to_i? || raise CommandError.new("unknown command: #{name}")
          run(Calamus::Actions::GotoLine.new(row_of(n)))
          nil
        }
      end

      private def yank : TUI::Cmd
        list = @view.selections
        text = copied
        @message = "copied #{list.size} selection#{list.size == 1 ? "" : "s"}"
        -> do
          Widgets::Clipboard.copy(text)
          nil.as(TUI::Msg?)
        end
      end

      # Runs *action* on the buffer, showing what goes wrong in the footer, and brings the cursor into view.
      private def run(action : Calamus::Action) : Nil
        guard { @view.run(action) }
        follow
      end

      private def guard(&) : Nil
        yield
      rescue e : Failure
        @message = e.message
      end

      private def handle_mouse(msg : TUI::MouseMsg) : Nil
        if msg.wheel?
          sideways = msg.button.wheel_left? || msg.button.wheel_right? || msg.shift?
          back = msg.button.wheel_up? || msg.button.wheel_left?
          if sideways
            scroll_sideways(back ? -@viewport.horizontal_step : @viewport.horizontal_step, row_at(msg.y))
          else
            delta = back ? -@viewport.wheel_delta : @viewport.wheel_delta
            row = row_at(msg.y)
            scroll(delta) unless row && row.fold >= 0 && scroll_fold(row.fold, delta)
          end
          return
        end
        return unless msg.button.left? && !msg.release?
        coord = coord_at(msg.x, msg.y) || return
        anchor = msg.motion? || msg.shift? ? @view.selections.main.anchor : coord
        guard { select_only(Calamus::Selection.new(anchor, coord)) }
        follow
      end

      # Returns the screen row at terminal row *y*.
      private def row_at(y : Int32) : ScreenRow?
        style = @viewport.style
        top = y - style.margin_top - style.border_top_size - style.padding_top
        return nil if top < 0 || top >= page
        @screen[@top + top]?
      end

      # Returns the buffer position at terminal cell *x*, *y*.
      private def coord_at(x : Int32, y : Int32) : Calamus::Coord?
        row = row_at(y) || @screen.last? || return nil
        return nil if row.line < 0
        style = @viewport.style
        col = Math.max(x - style.margin_left - style.border_left_size - style.padding_left - gutter, 0)
        col = wide? ? col + @x : row.buffer_column(col)
        Calamus::Coord.new(row.line, Pager.byte_at(@plain[row.line], col))
      end

      # Scrolls the box of *fold* *n* rows, back when negative; returns false when it cannot go further.
      private def scroll_fold(fold : Int32, n : Int32) : Bool
        first, last = @fold_rows[fold]
        limit = Math.max(last - first + 1 - fold_box, 0)
        top = @fold_tops[fold].clamp(0, limit)
        moved = (top + n).clamp(0, limit)
        return false if moved == top
        @fold_tops[fold] = moved
        build_screen
        true
      end

      # Returns the last buffer line of content line *n*, counted from 0.
      private def last_row_of(n : Int32) : Int32
        (@row_lines.bsearch_index { |line| line > n } || @row_lines.size) - 1
      end

      # Returns the first buffer line of content line *n*, counted from 1.
      private def row_of(n : Int32) : Int32
        @row_lines.bsearch_index { |line| line >= n - 1 } || Math.max(@row_lines.size - 1, 0)
      end

      private def select_only(selection : Calamus::Selection) : Nil
        @view.selections = Calamus::SelectionList.new(@view.buffer, selection)
      end

      # The rows of text in view.
      private def page : Int32
        Math.max(@viewport.max_height, 1)
      end

      private def gutter : Int32
        @show_line_numbers ? GUTTER : 0
      end

      private def cols : Int32
        Math.max(@viewport.max_width - gutter, 1)
      end

      # Whether lines keep their width and the text scrolls sideways.
      private def wide? : Bool
        !@soft_wrap
      end

      private def max_top : Int32
        Math.max(@screen.size - page, 0)
      end

      # Scrolls *n* rows down, back when negative, and moves the cursor into view when it leaves.
      private def scroll(n : Int32) : Nil
        @top = (@top + n).clamp(0, max_top)
        row = @screen_of_line[cursor.line.to_i]? || 0
        target = if row < @top
                   @screen[@top, page].find(&.line.>=(0))
                 elsif row >= @top + page
                   @screen[@top, page].reverse.find(&.line.>=(0))
                 end
        if target
          guard { select_only(Calamus::Selection.new(Calamus::Coord.new(target.line))) }
          follow
        end
      end

      # Scrolls the code block in *row* sideways by *n* columns, or the whole text with wrapping off.
      private def scroll_sideways(n : Int32, row : ScreenRow?) : Nil
        if row && row.block >= 0
          @shifts[row.block] = (@shifts[row.block] + n).clamp(0, @blocks[row.block].max_x + 1)
          build_screen
        elsif wide?
          @x = (@x + n).clamp(0, Math.max(@longest - cols, 0))
        end
      end

      private def view_motion(motion : ViewMotion) : Nil
        row = @screen_of_line[cursor.line.to_i]? || 0
        case motion
        in .center? then @top = (row - page // 2).clamp(0, max_top)
        in .top?    then @top = row.clamp(0, max_top)
        in .bottom? then @top = (row - page + 1).clamp(0, max_top)
        in .down?   then scroll(1)
        in .up?     then scroll(-1)
        in .left?   then scroll_sideways(-@viewport.horizontal_step, @screen[row]?)
        in .right?  then scroll_sideways(@viewport.horizontal_step, @screen[row]?)
        end
      end

      private def cursor : Calamus::Coord
        @view.selections.main.cursor
      end

      # Returns the columns the character at byte *byte* of *line* covers, 1 past its end.
      private def cell(line : String, byte : Int32) : Int32
        return 1 if byte >= line.bytesize
        Math.max(Ansi.width(line.byte_slice(byte)[0].to_s), 1)
      end

      # Scrolls the code block and the text so the main cursor is in view.
      private def follow : Nil
        return if @plain.empty?
        coord = cursor
        line = coord.line.to_i.clamp(0, @plain.size - 1)
        plain = @plain[line]
        col = Pager.width_at(plain, coord.column.to_i)
        width = cell(plain, coord.column.to_i)
        block = @line_block[line]? || -1
        @shifts.fill { |i| i == block ? @shifts[i] : 0 } if @code_mode.cut?
        if block >= 0 && (code = @line_code[line])
          if col >= code.prefix_width
            c = col - code.prefix_width
            if @code_mode.cut?
              # Only as far as the cursor needs, clear of the `…` at the right edge.
              shift = c + width > code.room - 1 ? c + width - code.room + 1 : 0
            else
              shift = @shifts[block]
              shift = c if c < shift
              shift = c + width - code.room if c + width > shift + code.room
            end
            @shifts[block] = shift.clamp(0, @blocks[block].max_x + 1)
          end
          if @code_mode.box?
            first = @blocks[block].lines.first.row
            index = line - first
            top = @tops[block]
            top = index if index < top
            top = index - box_height + 1 if index >= top + box_height
            @tops[block] = top
          end
        end
        if (fold = @line_fold[line]? || -1) >= 0
          first, last = @fold_rows[fold]
          height = fold_box
          index = line - first
          top = @fold_tops[fold].clamp(0, Math.max(last - first + 1 - height, 0))
          top = index if index < top
          top = index - height + 1 if index >= top + height
          @fold_tops[fold] = top
        end
        build_screen
        row = @screen_of_line[line]
        @top = row if row < @top
        @top = row - page + 1 if row >= @top + page
        @top = @top.clamp(0, max_top)
        return unless wide?
        @x = col if col < @x
        @x = col + width - cols if col + width > @x + cols
        @x = @x.clamp(0, Math.max(@longest + 1 - cols, 0))
      end

      # The most code rows a box shows.
      private def box_height : Int32
        Math.max(page // 2, 3)
      end

      # The most rows the box of a fold shows.
      private def fold_box : Int32
        @fold_height > 0 ? @fold_height : box_height
      end

      private def build_screen : Nil
        @screen.clear
        @screen_of_line = Array.new(@plain.size, -1)
        i = 0
        while i < @plain.size
          fold = @line_fold[i]? || -1
          if fold >= 0 && i == @fold_rows[fold][0]
            first, last = @fold_rows[fold]
            size = last - first + 1
            height = fold_box
            if size > height
              top = @fold_tops[fold] = @fold_tops[fold].clamp(0, size - height)
              frame = Style.new.faint.render("── #{top + 1}–#{top + height} of #{size} ──")
              @screen << ScreenRow.new(-1, 0, 0, 0, frame: frame, fold: fold)
              height.times { |k| add_row(i + top + k, fold) }
              i = last + 1
              next
            end
          end
          block = @line_block[i]
          if block >= 0 && @code_mode.box? && @blocks[block].lines.size > box_height
            lines = @blocks[block].lines
            height = box_height
            top = @tops[block] = @tops[block].clamp(0, lines.size - height)
            @screen << ScreenRow.new(-1, 0, 0, 0, block, frame(lines, top, height))
            height.times { |k| add_row(i + top + k) }
            i += lines.size
            next
          end
          add_row(i)
          i += 1
        end
      end

      private def add_row(line : Int32, fold : Int32 = -1) : Nil
        @screen_of_line[line] = @screen.size
        block = @line_block[line]
        @screen << if block >= 0 && (code = @line_code[line])
          # Cut mode scrolls only the cursor's line.
          shift = @code_mode.cut? && line != cursor.line.to_i ? 0 : @shifts[block]
          ScreenRow.new(line, code.prefix_width, shift, code.room, block)
        else
          ScreenRow.new(line, 0, 0, Int32::MAX, fold: fold)
        end
      end

      # Returns the row above a box: the block's indent and which of its *lines* show.
      private def frame(lines : Array(Markdown::CodeLine), top : Int32, height : Int32) : String
        indent = " " * lines.first.prefix_width
        indent + Style.new.faint.render("── #{top + 1}–#{top + height} of #{lines.size} ──")
      end

      private def visible_rows : Array(String)
        rows = @screen[@top, page]? || [] of ScreenRow
        lines = rows.map { |row| draw(row) }
        filler = @show_line_numbers ? @line_number_style.render("   ~ │ ") : ""
        (page - lines.size).times { lines << filler }
        lines
      end

      private def draw(row : ScreenRow) : String
        number = ""
        if @show_line_numbers
          line = row.line
          first = line >= 0 && (line == 0 || @row_lines[line - 1] != @row_lines[line])
          number = @line_number_style.render(first ? "#{(@row_lines[line] + 1).to_s.rjust(4)} │ " : "     │ ")
        end
        if frame = row.frame
          return number + frame
        end
        line = row.line
        text = @styled[line]
        text = if code = @line_code[line]
                 code_cells(row, code, text)
               elsif wide?
                 Ansi.cut(text, @x, @x + cols)
               else
                 Ansi.truncate(text, cols)
               end
        number + Pager.paint(text, paints(row)) + Ansi::RESET
      end

      # Returns the cells of the code line *code* that *row* shows: the prefix, then the code from the block's
      # shift, padded to the room and marked `…` where cut in `CodeMode::Cut`.
      private def code_cells(row : ScreenRow, code : Markdown::CodeLine, text : String) : String
        left = row.prefix + row.shift
        piece = Ansi.cut(text, left, left + row.room)
        used = Ansi.width(piece)
        piece += code.pad * (row.room - used) if used < row.room
        if @code_mode.cut?
          mark = code.pad.includes?(' ') ? code.pad.sub(' ', '…') : "…"
          piece = Ansi.truncate(piece, row.room - 1) + mark if code.width > row.shift + row.room
          piece = Ansi.truncate_left(piece, 1, mark) if row.shift > 0
        end
        Ansi.cut(text, 0, row.prefix) + piece
      end

      # Returns the selections and cursors on *row*, in the columns of the row.
      private def paints(row : ScreenRow) : Array(Paint)
        line = row.line
        plain = @plain[line]
        # 1 marks a selected column, 2 a cursor.
        marks = [] of Int8
        mark = ->(from : Int32, to : Int32, kind : Int8) do
          each_segment(row, from, to) do |a, b|
            marks.concat(Array(Int8).new(b - marks.size, 0_i8)) if marks.size < b
            (a...b).each { |c| marks[c] = kind if kind > marks[c] }
          end
        end
        @view.selections.each do |sel|
          min, max = sel.min, sel.max
          next if line < min.line.to_i || line > max.line.to_i
          next unless @focused || min != max
          from = min.line.to_i == line ? Pager.width_at(plain, min.column.to_i) : 0
          to = if max.line.to_i == line
                 Pager.width_at(plain, max.column.to_i) + cell(plain, max.column.to_i)
               else
                 Ansi.width(plain) + 1
               end
          mark.call(from, to, 1_i8)
          c = sel.cursor
          if @focused && c.line.to_i == line
            at = Pager.width_at(plain, c.column.to_i)
            mark.call(at, at + cell(plain, c.column.to_i), 2_i8)
          end
        end
        runs = [] of Paint
        start = 0
        marks.each_with_index do |kind, i|
          next if marks[i + 1]? == kind
          runs << Paint.new(start, i + 1, kind == 2 ? @match_highlight_style : @match_style) if kind > 0
          start = i + 1
        end
        runs
      end

      # Yields the stretches of the row's columns that columns *from* up to *to* of its buffer line show.
      private def each_segment(row : ScreenRow, from : Int32, to : Int32, & : Int32, Int32 ->) : Nil
        if row.block >= 0
          b = Math.min(to, row.prefix)
          yield from, b if b > from
          lo = row.prefix + row.shift
          a, b = Math.max(from, lo), Math.min(to, lo + row.room)
          yield a - row.shift, b - row.shift if b > a
        else
          x = wide? ? @x : 0
          a, b = Math.max(from - x, 0), Math.min(to - x, cols)
          yield a, b if b > a
        end
      end

      # Lays the content out again after the block, keeping the cursor on the same content line, or the same
      # share of the text when the view changes between rendered and raw.
      private def relayout(& : ->) : Nil
        line = cursor.line.to_i
        size = @plain.size
        key = @row_lines[line]?
        basis = {@rendered, @rendered && @soft_wrap, @rendered ? cols : 0}
        # Where the selections and the top of the view are in the content, to put them back.
        spots = @view.selections.map { |sel| {spot(sel.anchor), spot(sel.cursor)} }
        main = @view.selections.main_index
        top_row = @screen[@top..]?.try(&.find(&.line.>=(0)))
        top_spot = top_row.try { |r| spot(Calamus::Coord.new(r.line)) }
        top_gap = top_row ? (@screen_of_line[top_row.line]? || @top) - @top : 0
        yield
        return if @term_width == 0
        lay_out
        same = basis == {@rendered, @rendered && @soft_wrap, @rendered ? cols : 0}
        target = if key && same
                   row_of(key + 1)
                 elsif size > 0
                   (line.to_f * @plain.size / size).round.to_i
                 else
                   0
                 end
        old = @view.buffer
        @view.buffer = new_buffer
        @editor.buffers.delete(old)
        target = target.clamp(0, Math.max(@plain.size - 1, 0))
        if same && !@plain.empty? && spots.all? { |(a, c)| a && c } && top_spot
          kept = spots.map { |(a, c)| Calamus::Selection.new(place(a.not_nil!), place(c.not_nil!)) }
          guard { @view.selections = Calamus::SelectionList.new(@view.buffer, kept, main_index: main.clamp(0, kept.size - 1)) }
          build_screen
          @top = ((@screen_of_line[place(top_spot).line.to_i]? || 0) - top_gap).clamp(0, max_top)
        else
          guard { select_only(Calamus::Selection.new(Calamus::Coord.new(target))) }
          @top = 0
          @x = 0
        end
        follow
      end

      # Returns *coord* as its content line, its row in that line and its byte column.
      private def spot(coord : Calamus::Coord) : {Int32, Int32, Int32}?
        row = coord.line.to_i
        line = @row_lines[row]? || return nil
        {line, row - row_of(line + 1), coord.column.to_i}
      end

      # Returns the buffer position of *spot*, kept within the text the content line now has.
      private def place(spot : {Int32, Int32, Int32}) : Calamus::Coord
        line, offset, column = spot
        first = row_of(line + 1)
        row = (first + offset).clamp(first, Math.max(last_row_of(line), first)).clamp(0, @plain.size - 1)
        text = @plain[row]
        column = column.clamp(0, text.bytesize)
        while column > 0 && column < text.bytesize && (text.byte_at(column) & 0xC0) == 0x80
          column -= 1
        end
        Calamus::Coord.new(row, column)
      end

      private def new_buffer : Calamus::Buffer
        @buffers += 1
        @editor.buffers.create("pager#{@buffers}", @plain.join('\n'), read_only: true, undo_enabled: false)
      end

      # Lays the content out for the screen: the rendering or the raw text, one row per buffer line.
      private def lay_out : Nil
        # A fold keeps its place in its box; one showing its last rows keeps showing them as it grows.
        kept = {} of Int32 => Int32
        @fold_rows.each_with_index do |(first, last), f|
          key = @row_lines[first]? || next
          top = @fold_tops[f]
          kept[key] = top >= last - first + 1 - fold_box ? Int32::MAX : top
        end
        @viewport.height = Math.max(@term_height - 1, 0)
        @viewport.width = @term_width
        @viewport.gutter = nil
        @viewport.horizontal = false
        @styled.clear
        @row_lines.clear
        @blocks = [] of Markdown::CodeBlock
        prefixes = [] of Int32
        if @rendered
          fit = @soft_wrap ? @code_mode.fit : Markdown::CodeFit::Flow
          layout = @render.call(@soft_wrap ? cols : 0, fit)
          @styled.concat(layout.text.split('\n'))
          @blocks = layout.blocks if fit.keep?
          # Rows that continue a wrapped code line share its line, so modes and goto agree on line numbers.
          continued = Array.new(@styled.size, false)
          prefixes = Array.new(@styled.size, 0)
          layout.blocks.each do |block|
            block.lines.each do |code|
              rows = fit.wrap? && code.width > code.room ? (code.width + code.room - 1) // code.room : 1
              rows.times do |r|
                row = code.row + r
                next if row >= @styled.size
                prefixes[row] = code.prefix_width
                continued[row] = r > 0
              end
            end
          end
          line = -1
          continued.each { |c| @row_lines << (c ? line : (line += 1)) }
        else
          @source.chomp.split('\n').each_with_index do |line, i|
            line = line.gsub('\t', "    ")
            width = Ansi.width(line)
            if @soft_wrap && width > cols
              (0...width).step(cols).each do |left|
                @styled << Ansi.cut(line, left, left + cols)
                @row_lines << i
              end
            else
              @styled << line
              @row_lines << i
            end
          end
        end
        # A rendering pads its rows to the width, which selections should not take.
        @plain = @styled.map { |l| @rendered ? Ansi.strip(l).rstrip(' ') : Ansi.strip(l) }
        @longest = @plain.max_of? { |l| Ansi.width(l) } || 0
        @line_prefix = @rendered ? prefixes : Array.new(@styled.size, 0)
        @line_code = Array(Markdown::CodeLine?).new(@styled.size, nil)
        @line_block = Array.new(@styled.size, -1)
        @blocks.each_with_index do |block, b|
          block.lines.each do |code|
            @line_code[code.row] = code
            @line_block[code.row] = b
          end
        end
        @shifts = Array.new(@blocks.size, 0)
        @tops = Array.new(@blocks.size, 0)
        @line_fold = Array.new(@styled.size, -1)
        @fold_rows = [] of {Int32, Int32}
        @fold_tops = [] of Int32
        return if @rendered
        lines = @row_lines.last? || -1
        @folds.each do |fold|
          next if fold.begin > fold.end || fold.begin < 0 || fold.end > lines
          first, last = row_of(fold.begin + 1), last_row_of(fold.end)
          next if (first..last).any? { |l| @line_fold[l] >= 0 }
          (first..last).each { |l| @line_fold[l] = @fold_rows.size }
          @fold_rows << {first, last}
          @fold_tops << (kept[fold.begin]? || Int32::MAX)
        end
      end
    end
  end
end
