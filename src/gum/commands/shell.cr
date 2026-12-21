module Gum::Commands
  # `gum shell`: runs commands typed on a prompt and shows each with its output as a block in a pager above it.
  module Shell
    def self.run(v : CLI::Values) : Nil
      model = Model.new(shell: v.string("shell").presence || Gum.context["SHELL"]?.presence || "/bin/sh",
        prompt: v.string("prompt"), prompt_style: v.style("prompt."), placeholder: v.string("placeholder"),
        command_style: v.style("command."), status_style: v.style("status."),
        history_path: history_path(v.string("history")), scrollback: v.int("scrollback"),
        match_style: v.style("match."), match_highlight_style: v.style("match-highlight."),
        max_lines: v.int("max-lines"), block_height: v.int("block-height"),
        fold: FoldPolicy.parse(v.string("fold")), border: Border::NAMED[v.string("border")],
        border_style: v.style("border."))
      TUI::Program.new(model, alt_screen: true, mouse: true, drag: true).run
    end

    # Returns the history file *path* names: the default under `$XDG_STATE_HOME` when empty, none for `-`.
    def self.history_path(path : String) : String?
      return nil if path == "-"
      return path unless path.empty?
      state = Gum.context["XDG_STATE_HOME"]?.presence || Path.home.join(".local", "state").to_s
      File.join(state, "gum", "shell_history")
    end

    # Returns how a command that ended with *status* failed, as its block shows it, or nil when it succeeded.
    def self.note(status : Process::Status) : String?
      if status.signal_exit?
        status.exit_signal?.try(&.to_s.downcase) || "signal"
      elsif (code = status.exit_code?) && code != 0
        "exit #{code}"
      end
    end

    # Returns *dir* with the home directory as `~`.
    def self.place(dir : String) : String
      home = Path.home.to_s
      return dir unless home.size > 1 && (dir == home || dir.starts_with?("#{home}/"))
      "~#{dir[home.size..]}"
    end

    # Returns *span* as a short time: `12ms`, `1.2s` or `1m05s`.
    def self.duration(span : Time::Span) : String
      ms = span.total_milliseconds
      return "#{ms.round.to_i}ms" if ms < 1000
      return "#{(ms / 1000).round(1)}s" if ms < 60_000
      seconds = span.total_seconds.to_i
      "#{seconds // 60}m#{(seconds % 60).to_s.rjust(2, '0')}s"
    end

    # Words that open and close a compound command, and by how much.
    KEYWORDS = {"if" => 1, "case" => 1, "for" => 1, "while" => 1, "until" => 1, "select" => 1, "{" => 1,
                "fi" => -1, "esac" => -1, "done" => -1, "}" => -1}
    # Words after which a command starts.
    LEADERS = %w(if then else elif do while until ! { time)

    # Returns whether *text* reads as a shell command that goes on: a trailing `\`, `|`, `&&` or `||`, an open
    # quote or parenthesis, an `if`, `case`, loop or `{` without its end, or a heredoc without its end line.
    def self.incomplete?(text : String) : Bool
      chars = text.chars
      quote : Char? = nil
      depth = 0
      balance = 0
      heredocs = [] of {String, Bool}
      word = String::Builder.new
      command = true
      trailing = false
      ends = ->(w : String) do
        unless w.empty?
          balance += KEYWORDS[w]? || 0 if command
          command = command && (LEADERS.includes?(w) || KEYWORDS[w]?.try(&.> 0) || false)
          trailing = false
        end
        nil
      end
      i = 0
      while i < chars.size
        c = chars[i]
        if q = quote
          if c == '\\' && q != '\''
            i += 2
            next
          end
          quote = nil if c == q
          i += 1
          next
        end
        case c
        when '\\'
          return true if i == chars.size - 1
          word << c << chars[i + 1]
          i += 2
          next
        when '\'', '"', '`'
          quote = c
          word << c
        when '#'
          if word.empty?
            while i + 1 < chars.size && chars[i + 1] != '\n'
              i += 1
            end
          else
            word << c
          end
        when ' ', '\t'
          ends.call(word.to_s)
          word = String::Builder.new
        when '\n'
          ends.call(word.to_s)
          word = String::Builder.new
          command = true unless trailing
          until heredocs.empty?
            term, dash = heredocs.shift
            loop do
              return true if i + 1 >= chars.size
              stop = (i + 1...chars.size).find { |k| chars[k] == '\n' } || chars.size
              line = chars[i + 1...stop].join
              i = stop
              break if (dash ? line.lstrip('\t') : line) == term
            end
          end
        when ';', '&', '|', '(', ')', '<'
          ends.call(word.to_s)
          word = String::Builder.new
          case c
          when ';'
            command = true
            trailing = false
          when '&', '|'
            double = chars[i + 1]? == c
            i += 1 if double
            trailing = double || c == '|'
            command = true
          when '('
            depth += 1
            command = true
          when ')'
            depth -= 1
            command = true
          when '<'
            if chars[i + 1]? == '<' && chars[i + 2]? != '<'
              i += 2
              dash = chars[i]? == '-'
              i += 1 if dash
              while chars[i]?.try(&.in?(' ', '\t'))
                i += 1
              end
              start = i
              while (d = chars[i]?) && !d.whitespace? && !d.in?(';', '&', '|', '<', '>', '(', ')')
                i += 1
              end
              term = chars[start...i].join.delete("'\"\\")
              heredocs << {term, dash} unless term.empty?
              next
            end
          end
        else
          word << c
        end
        i += 1
      end
      ends.call(word.to_s)
      !quote.nil? || depth > 0 || balance > 0 || !heredocs.empty? || trailing
    end

    # Output of a running command.
    class OutputMsg < TUI::Msg
      getter job : Int32
      getter text : String

      def initialize(@job : Int32, @text : String)
      end
    end

    # The end of a running command.
    class DoneMsg < TUI::Msg
      getter job : Int32
      getter status : Process::Status

      def initialize(@job : Int32, @status : Process::Status)
      end
    end

    # The moment to show how long the running command *job* has run.
    class TickMsg < TUI::Msg
      getter job : Int32

      def initialize(@job : Int32)
      end
    end

    # Output as lines a pager can show: colours kept, other terminal controls dropped, a carriage return starting
    # its line over, and only the last *limit* lines kept.
    class Scrollback
      # A terminal control sequence: CSI, OSC, a character set choice or a two-byte escape.
      SEQUENCE = /\e(?:\[[0-9;:?<>=]*[ -\/]*[@-~]|\][^\a\e]*(?:\a|\e\\)|[()][0-9A-Za-z]|[^\[\]()])/

      getter lines = [] of String
      getter partial = ""
      @pending = ""
      @return = false

      def initialize(@limit : Int32 = 10_000)
      end

      # Adds *chunk*, which may end inside a control sequence.
      def <<(chunk : String) : self
        text = @pending + chunk
        @pending = ""
        if i = text.rindex('\e')
          m = SEQUENCE.match(text, i)
          if m.nil? || m.begin != i
            @pending = text[i..] if text.size - i < 256
            text = text[0, i]
          end
        end
        text = text.gsub(SEQUENCE) { |s| s.starts_with?("\e[") && s.ends_with?('m') ? s : "" }
        segment = String::Builder.new
        text.each_char do |c|
          if @return
            @return = false
            if c != '\n'
              segment = String::Builder.new
              @partial = ""
            end
          end
          case c
          when '\n'
            @partial += segment.to_s
            segment = String::Builder.new
            commit
          when '\r'
            @partial += segment.to_s
            segment = String::Builder.new
            @return = true
          when '\b'
            @partial += segment.to_s
            segment = String::Builder.new
            @partial = @partial[0...-1] unless @partial.empty?
          when '\t', '\e'
            segment << c
          else
            segment << c unless c.ord < 0x20 || c.ord == 0x7f
          end
        end
        @partial += segment.to_s
        self
      end

      # Adds *line* as a line of its own, after the line being written.
      def line(line : String) : Nil
        commit unless @partial.empty?
        @lines << line
        trim
      end

      def clear : Nil
        @lines.clear
        @partial = ""
        @pending = ""
        @return = false
      end

      def text : String
        @partial.empty? ? @lines.join('\n') : (@lines + [@partial]).join('\n')
      end

      private def commit : Nil
        @lines << @partial
        @partial = ""
        trim
      end

      private def trim : Nil
        @lines.shift(@lines.size - @limit) if @lines.size > @limit
      end
    end

    # How a block shows its output: in a box that scrolls, whole, or not at all.
    enum Fold
      Box
      Full
      Header

      # Returns the next way, after `Header` the first.
      def succ : Fold
        Fold.from_value((value + 1) % 3)
      end
    end

    # How blocks start: `Auto` boxes long output but shows a failed command's whole, `All` boxes every block and
    # `None` shows every block whole.
    enum FoldPolicy
      Auto
      All
      None
    end

    # A command and its output.
    class Block
      getter id : Int32
      getter command : String
      getter output : Scrollback
      property fold : Fold
      # Whether the user changed `#fold`, which the end of the command then leaves alone.
      property? folded_by_hand = false
      # Whether the command is one of the prompt's `/` commands rather than a shell command.
      property? slash = false
      getter started = Time.instant
      getter elapsed : Time::Span? = nil
      getter note : String? = nil
      getter? failed = false

      def initialize(@id : Int32, @command : String, @fold : Fold, limit : Int32)
        @output = Scrollback.new(limit)
      end

      def running? : Bool
        @elapsed.nil?
      end

      # Ends the block, *failed* or not, with *note* shown beside the command.
      def finish(@failed : Bool, @note : String? = nil) : Nil
        @elapsed = Time.instant - @started
      end

      # Returns the output lines, the line being written included, without blank lines at the end.
      def lines : Array(String)
        all = @output.partial.empty? ? @output.lines.dup : @output.lines + [@output.partial]
        while all.last?.try { |l| Ansi.strip(l).blank? }
          all.pop
        end
        all
      end
    end

    # The content lines of a block: its first header line, its first output line and its last line.
    record Span, header : Int32, body : Int32, last : Int32

    # A command running on a pseudo-terminal.
    class Job
      getter id : Int32
      getter process : Process
      getter pty : Term::Pty

      # Starts *argv* on a pseudo-terminal of *cols* by *rows*.
      #
      # Raises `Gum::Error` when it cannot start.
      def initialize(@id : Int32, argv : Array(String), cols : Int32, rows : Int32)
        @pty = Term::Pty.new(cols, rows)
        @process = begin
          @pty.spawn(argv)
        rescue e
          @pty.close
          raise e
        end
        @pty.release
      end

      # Returns the output that arrives within a moment of the next, or nil once the terminal closes.
      def read : String?
        @pty.read_text
      end

      # Sends *text* to the command's input.
      def write(text : String) : Nil
        @pty.write(text.to_slice)
      end

      # Sends *signal* to the job in the command's foreground, as ctrl+c does on a terminal.
      def signal(signal : Signal) : Nil
        @pty.signal(signal) || Term.signal_group(@process, signal)
      end

      def close : Nil
        @pty.close
      end
    end

    # The prompt: a text area that grows with its lines, over a line of hints unless the shell's box shows them.
    class Prompt < TUI::Model
      getter area : Widgets::TextArea
      property hint = ""
      property? hint_line = true
      @width = 0

      def initialize(@area : Widgets::TextArea, @hint_style : Style)
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        if msg.is_a?(TUI::ResizeMsg)
          @width = msg.width
          @area.width = msg.width
          @area.height = Math.max(msg.height - (@hint_line ? 1 : 0), 1)
          return nil
        end
        @area.update(msg)
      end

      def view : String
        return @area.view unless @hint_line
        @area.view + "\n" + Ansi.truncate(@hint_style.render(@hint), @width)
      end

      def focused=(value : Bool) : Nil
        value ? @area.focus : @area.blur
      end
    end

    # What a key in the output pane does.
    enum OutputAction
      Prompt
      Next
      Previous
      Fold
      FoldAll
      Rerun
      Recall
      Drop
      Interrupt
    end

    # A key the output pane adds to the pager's.
    record OutputKey, keys : Array(String), label : String, help : String, action : OutputAction

    # What a key at the prompt does.
    enum PromptAction
      Submit
      Interrupt
      EndInput
      Clear
      Older
      Newer
      PageUp
      PageDown
      BlockUp
      BlockDown
      Output
      FoldLast
      Search
      Wrap
    end

    # The output pane above the prompt.
    class Model < TUI::Model
      BUILTINS = %w(cd export unset)

      OUTPUT_KEYS = [
        OutputKey.new(%w(i a esc), "i a esc", "back to the prompt", OutputAction::Prompt),
        OutputKey.new(%w(ctrl+n), "ctrl+n", "next command", OutputAction::Next),
        OutputKey.new(%w(ctrl+p), "ctrl+p", "previous command", OutputAction::Previous),
        OutputKey.new(%w(o), "o", "fold: box, whole, header", OutputAction::Fold),
        OutputKey.new(%w(O), "O", "fold every command so", OutputAction::FoldAll),
        OutputKey.new(%w(r), "r", "run again", OutputAction::Rerun),
        OutputKey.new(%w(R), "R", "edit in the prompt", OutputAction::Recall),
        OutputKey.new(%w(d), "d", "drop the command", OutputAction::Drop),
        OutputKey.new(%w(ctrl+c), "ctrl+c", "interrupt", OutputAction::Interrupt),
      ]

      # The text objects the output pane adds, after the keys, in the help pane.
      OBJECT_HELP = [{"alt+i o", "a command's output"}, {"alt+a o", "a command with its output"}]

      PROMPT_KEYS = {
        "enter" => PromptAction::Submit, "ctrl+c" => PromptAction::Interrupt, "ctrl+d" => PromptAction::EndInput,
        "ctrl+l" => PromptAction::Clear, "up" => PromptAction::Older, "down" => PromptAction::Newer,
        "pgup" => PromptAction::PageUp, "shift+pgup" => PromptAction::PageUp,
        "pgdown" => PromptAction::PageDown, "shift+pgdown" => PromptAction::PageDown,
        "alt+up" => PromptAction::BlockUp, "alt+down" => PromptAction::BlockDown, "esc" => PromptAction::Output,
        "ctrl+o" => PromptAction::FoldLast, "ctrl+r" => PromptAction::Search, "ctrl+w" => PromptAction::Wrap,
      }

      FOOTER = [
        Widgets::Binding.new(%w(i), "i", "prompt"),
        Widgets::Binding.new(%w(ctrl+n), "ctrl+n/p", "command"),
        Widgets::Binding.new(%w(o), "o", "fold"),
        Widgets::Binding.new(%w(y), "y", "copy"),
        Widgets::Binding.new(%w(f1), "f1", "help"),
        Widgets::Binding.new(%w(q), "q", "quit"),
      ]

      OK_STYLE   = Style.new.foreground("2")
      FAIL_STYLE = Style.new.foreground("1")

      # The longest a double click takes.
      DOUBLE_CLICK = 400.milliseconds

      getter panes : TUI::Panes
      getter output : Pager::Model
      getter blocks = [] of Block
      getter job : Job?
      getter history = [] of String
      @spans = [] of Span
      @prompt : Prompt
      @limit : Int32
      @prompt_text : String
      @jobs = 0
      @ids = 0
      # The entry of `#history` the prompt shows while browsing it, and the text typed before.
      @browsing : Int32? = nil
      @draft = ""
      # The text searched for in the history with `ctrl+r`, and the entry found last.
      @search : {String, Int32}? = nil
      # The block clicked last, when, and its fold before the click.
      @click : {Int32, Time::Instant, Fold}? = nil
      # A command a key of the output pane starts, which `#update` returns itself so its answers come back here
      # and not to the pane.
      @later : TUI::Cmd? = nil
      # Whether the prompt takes a `/` command, and the commands it took.
      @command_mode = false
      @command_history = [] of String
      # The block of each terminal a `!` command runs on, by the terminal's id.
      @terminals = {} of Int32 => Int32
      # The working directory and environment of the commands.
      @dir : String = Gum.context.dir || Dir.current
      @vars : Hash(String, String) = Gum.context.vars.try(&.dup) || ENV.to_h

      def initialize(*, @shell : String, prompt : String, prompt_style : Style, @placeholder : String,
                     @command_style : Style, @status_style : Style, @history_path : String?, scrollback : Int32,
                     match_style : Style, match_highlight_style : Style, @max_lines : Int32 = 10,
                     @block_height : Int32 = 15, @fold : FoldPolicy = FoldPolicy::Auto,
                     border : Border = Border::NONE, border_style : Style = Style.new)
        @limit = Math.max(scrollback, 1)
        @prompt_text = prompt
        @output = Pager::Model.new(Widgets::Viewport.new(0), "", Pager.renderer(""), rendered: false,
          show_line_numbers: false, line_number_style: Style.new, soft_wrap: true, match_style: match_style,
          match_highlight_style: match_highlight_style)
        area = Widgets::TextArea.new
        area.prompt = prompt
        area.show_line_numbers = false
        area.placeholder = @placeholder
        area.styles = Widgets::TextArea::Styles.new(cursor_line: Style.new, end_of_buffer: Style.new,
          prompt: prompt_style)
        area.insert_newline = Widgets::Binding.new(%w(alt+enter ctrl+j))
        @prompt = Prompt.new(area, @status_style)
        @prompt.hint_line = border.none?
        @box = TUI.column(
          TUI.pane("output", @output, closable: false),
          TUI.pane("prompt", @prompt, TUI::Size.cells(prompt_rows(1)), closable: false), frame: border)
        @box.frame_style = border_style
        @panes = TUI::Panes.new(@box)
        @panes.divider_style = border_style unless border.none?
        @panes.focus(@panes["prompt"])
        @panes.on_quit { |leaf, interrupted| pane_quit(leaf, interrupted) }
        @output.footer_keys = FOOTER
        @output.fold_height = Math.max(@block_height, 0)
        @output.extra_help = [{"Blocks", OUTPUT_KEYS.map { |k| {k.label, k.help} } + OBJECT_HELP}]
        keys = {} of String => Proc(Int32, TUI::Cmd?)
        OUTPUT_KEYS.each do |k|
          action = k.action
          k.keys.each { |name| keys[name] = ->(n : Int32) { output_key(action, n).as(TUI::Cmd?) } }
        end
        @output.extra_keys = keys
        @output.extra_objects = {'o' => ->(inner : Bool) { object(inner) }}
        add_commands
        load_history
        update_hint
      end

      def init : TUI::Cmd?
        @panes.init
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        cmd = handle(msg)
        later, @later = @later, nil
        update_hint
        TUI.batch(cmd, later)
      end

      private def handle(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when OutputMsg
          job = @job
          return nil unless job && job.id == msg.job
          running.try(&.output.<<(msg.text))
          refresh
          read(job)
        when DoneMsg
          finish(msg) if @job.try(&.id) == msg.job
          nil
        when TickMsg
          return nil unless @job.try(&.id) == msg.job
          refresh
          tick(msg.job)
        when TUI::ResizeMsg
          cmd = @panes.update(msg)
          resize_job
          cmd
        when TUI::KeyMsg
          key(msg) || TUI.batch(@panes.update(msg), fit_prompt)
        when TUI::MouseMsg
          click(msg) || @panes.update(msg)
        else
          TUI.batch(@panes.update(msg), fit_prompt)
        end
      end

      def view : String
        @panes.view
      end

      # Returns the prompt's text area.
      def area : Widgets::TextArea
        @prompt.area
      end

      # Runs *line*: a builtin, `!` and a command that gets the whole terminal, or a command whose output its
      # block shows.
      def submit(line : String) : TUI::Cmd?
        @output.message = nil
        line = line.strip
        return nil if line.empty?
        remember(line)
        if line.starts_with?('!')
          rest = line[1..].strip
          return nil if rest.empty?
          return terminal(add_block(line), rest)
        end
        args = begin
          Process.parse_arguments_posix(line)
        rescue ArgumentError
          [] of String
        end
        if (name = args.first?) && BUILTINS.includes?(name) && plain?(line)
          return builtin(line, name, args[1..])
        end
        start(line)
      end

      # Handles a key for the prompt, or returns nil to pass it on.
      private def key(msg : TUI::KeyMsg) : TUI::Cmd?
        return nil if @panes.pending? || @panes.focused.try(&.name) != "prompt"
        name = msg.key.to_s
        if (search = @search) && name != "ctrl+r"
          @search = nil
          if name == "esc"
            area.value = search[0]
            update_hint
            return true_cmd
          end
          update_hint
        end
        return command_key(name) if @command_mode
        # While a command runs the prompt is its input, so a / goes to it.
        if name == "/" && area.value.empty? && @job.nil?
          command_mode(true)
          return true_cmd
        end
        action = PROMPT_KEYS[name]? || return nil
        prompt_key(action, msg)
      end

      private def prompt_key(action : PromptAction, msg : TUI::KeyMsg) : TUI::Cmd?
        job = @job
        case action
        in .submit?
          text = area.value
          if job
            area.value = ""
            job.write(text + "\n")
            return TUI.batch(true_cmd, fit_prompt)
          end
          # An empty last line runs what reads as unfinished all the same.
          if Shell.incomplete?(text) && !text.ends_with?('\n')
            return TUI.batch(area.update(TUI::KeyMsg.new(TUI::Key.new("j", ctrl: true))), fit_prompt, true_cmd)
          end
          area.value = ""
          @browsing = nil
          TUI.batch(submit(text) || true_cmd, fit_prompt)
        in .interrupt?
          if job
            job.signal(Signal::INT)
          else
            area.value = ""
            @browsing = nil
          end
          TUI.batch(true_cmd, fit_prompt)
        in .end_input?
          if job
            job.write("\u0004")
            true_cmd
          elsif area.value.empty?
            quit
          end
        in .clear?
          clear
          true_cmd
        in .older?, .newer?
          return nil if job
          lines = area.value.count('\n')
          return nil if action.older? ? area.line > 0 : area.line < lines
          browse(@history, action.older? ? -1 : 1)
          TUI.batch(true_cmd, fit_prompt)
        in .page_up?, .page_down?
          key = TUI::Key.new(action.page_up? ? "pgup" : "pgdown")
          @panes.deliver(@panes["output"], TUI::KeyMsg.new(key)) || true_cmd
        in .block_up?, .block_down?
          jump(action.block_up? ? -1 : 1)
          true_cmd
        in .output?
          to_output
        in .fold_last?
          if last = @blocks.last?
            cycle(last)
            refresh
          end
          true_cmd
        in .search?
          search
          TUI.batch(true_cmd, fit_prompt)
        in .wrap?
          area.soft_wrap = !area.soft_wrap?
          TUI.batch(true_cmd, fit_prompt)
        end
      end

      # Runs a key of the output pane; what it starts waits in `@later`.
      private def output_key(action : OutputAction, count : Int32) : Nil
        n = Math.max(count, 1)
        case action
        in .prompt?
          @later = @panes.focus(@panes["prompt"])
        in .next?
          jump(n)
        in .previous?
          jump(-n)
        in .interrupt?
          @job.try(&.signal(Signal::INT))
        in .fold?
          index = block_at(@output.content_line) || return nil
          fold_blocks([index], next_fold(@blocks[index].fold))
        in .fold_all?
          index = block_at(@output.content_line) || return nil
          fold_blocks((0...@blocks.size).to_a, next_fold(@blocks[index].fold), index)
        in .rerun?
          index = block_at(@output.content_line) || return nil
          @later = run_again(@blocks[index])
        in .recall?
          index = block_at(@output.content_line) || return nil
          @later = recall(@blocks[index])
        in .drop?
          index = block_at(@output.content_line) || return nil
          drop(index)
        end
        nil
      end

      # Returns the content lines of the block at the cursor: its output when *inner*, else all of it.
      private def object(inner : Bool) : Range(Int32, Int32)?
        index = block_at(@output.content_line) || return nil
        span = @spans[index]
        return span.header..span.last unless inner
        span.last >= span.body ? span.body..span.last : nil
      end

      # Cycles a block's fold, or recalls its command on a double click, when a click lands on its header.
      private def click(msg : TUI::MouseMsg) : TUI::Cmd?
        return nil unless msg.button.left? && !msg.release? && !msg.motion? && !msg.shift?
        rect = @panes["output"].rect
        return nil unless rect.contains?(msg.x, msg.y) && @panes.visible.includes?(@panes["output"])
        line = @output.content_line_at(msg.y - rect.y) || return nil
        index = block_at(line) || return nil
        span = @spans[index]
        return nil unless line < span.body
        block = @blocks[index]
        now = Time.instant
        if (last = @click) && last[0] == block.id && now - last[1] < DOUBLE_CLICK
          @click = nil
          block.fold = last[2]
          refresh
          return recall(block)
        end
        @click = {block.id, now, block.fold}
        cycle(block)
        refresh
        goto_block(index)
        true_cmd
      end

      # A command that does nothing, which tells `#update` the key is handled.
      private def true_cmd : TUI::Cmd
        ->{ nil.as(TUI::Msg?) }
      end

      private def pane_quit(leaf : TUI::Leaf, interrupted : Bool) : TUI::Cmd?
        if (term = leaf.model.as?(Widgets::Terminal)) && (id = @terminals.delete(term.id))
          if block = @blocks.find { |b| b.id == id }
            note = term.status.try { |s| Shell.note(s) }
            text = term.text
            block.output << text + "\n" unless text.empty?
            block.finish(!note.nil?, note)
            settle(block)
          end
          term.close
          cmd = @panes.close(leaf)
          refresh
          return TUI.batch(cmd, @panes.focus(@panes["prompt"]), tail, fit_prompt)
        end
        if leaf.name == "output" && !interrupted
          return quit
        end
        @panes.focus(@panes["prompt"])
      end

      # Returns the context commands run in: the shell's directory and environment, which `cd`, `export` and
      # `unset` change, with the streams of the context the shell started in.
      private def context : Context
        outer = Gum.context
        Context.new(outer.stdin, outer.stdout, outer.stderr, @vars, @dir)
      end

      # Returns whether a command runs, at the prompt or on a terminal.
      private def busy? : Bool
        !@job.nil? || !@terminals.empty?
      end

      private def busy_message : String
        @job ? "a command is still running: ctrl+c interrupts it" : "a ! command is still open: ctrl+space k goes to it"
      end

      # Quits, unless a command still runs.
      private def quit : TUI::Cmd?
        return TUI::QUIT unless busy?
        @output.message = busy_message
        true_cmd
      end

      # Runs *command* for *block* on a terminal shown in place of the output until it ends.
      private def terminal(block : Block, command : String) : TUI::Cmd?
        rect = @panes["output"].rect
        term = begin
          Gum.with_context(context) { Widgets::Terminal.new([@shell, "-c", command], rect.width, rect.height) }
        rescue e : Error
          block.finish(true, e.message)
          settle(block)
          refresh
          return tail
        end
        term.label = command
        @terminals[term.id] = block.id
        TUI.batch(@panes.cover(TUI.pane("term #{block.id}", term), @panes["output"]), tail)
      end

      private def to_output : TUI::Cmd?
        goto_block(@blocks.size - 1) unless @blocks.empty?
        @panes.focus(@panes["output"]) || true_cmd
      end

      # Puts the command of *block* in the prompt, a `/` command in command mode.
      private def recall(block : Block) : TUI::Cmd?
        command_mode(block.slash?)
        area.value = block.command
        @browsing = nil
        TUI.batch(@panes.focus(@panes["prompt"]), fit_prompt, true_cmd)
      end

      # Runs the command of *block* again.
      private def run_again(block : Block) : TUI::Cmd?
        return run_command(block.command) || true_cmd if block.slash?
        if @job
          @output.message = "a command is still running"
          return true_cmd
        end
        submit(block.command) || true_cmd
      end

      # Folds the blocks at *indices* so, keeping the cursor on the block at *at*.
      private def fold_blocks(indices : Array(Int32), fold : Fold, at : Int32 = indices.first) : Nil
        indices.each do |i|
          @blocks[i].fold = fold
          @blocks[i].folded_by_hand = true
        end
        refresh
        goto_block(at)
      end

      # Drops the block at *index*, unless its command still runs.
      private def drop(index : Int32) : Nil
        if @blocks[index].running?
          @output.message = "the command is still running"
          return
        end
        @blocks.delete_at(index)
        refresh
        goto_block(Math.min(index, @blocks.size - 1)) unless @blocks.empty?
      end

      # Switches the prompt to taking `/` commands, or back to shell commands, empty either way.
      private def command_mode(on : Bool) : Nil
        @command_mode = on
        @browsing = nil
        area.prompt = on ? "/".ljust(Ansi.width(@prompt_text)) : @prompt_text
        area.value = ""
      end

      # Handles a key while the prompt takes a `/` command, or returns nil to let the prompt type it.
      private def command_key(name : String) : TUI::Cmd?
        case name
        when "enter"
          line = area.value.strip
          command_mode(false)
          return TUI.batch(true_cmd, fit_prompt) if line.empty?
          @command_history << line unless @command_history.last? == line
          TUI.batch(run_command(line), fit_prompt, true_cmd)
        when "esc", "ctrl+c"
          command_mode(false)
          TUI.batch(true_cmd, fit_prompt)
        when "backspace"
          return nil unless area.value.empty?
          command_mode(false)
          true_cmd
        when "/"
          return nil unless area.value.empty?
          command_mode(false)
          area.value = "/"
          true_cmd
        when "tab"
          area.value = @output.commands.complete(area.value)
          true_cmd
        when "up", "down"
          browse(@command_history, name == "up" ? -1 : 1)
          TUI.batch(true_cmd, fit_prompt)
        end
      end

      # Runs the `/` command *line*, reporting what goes wrong in the output's footer.
      private def run_command(line : String) : TUI::Cmd?
        @output.message = nil
        @output.commands.run(line)
      rescue e : Pager::CommandError
        @output.message = e.message
        nil
      end

      # Returns the indices of the blocks *args* names by number (`3` or `#3`), or the block at the output's
      # cursor while the output has the focus, else the last block.
      #
      # Raises `Pager::CommandError` for a number no block has, or when there are no blocks.
      private def targets(args : Array(String)) : Array(Int32)
        raise Pager::CommandError.new("no commands yet") if @blocks.empty?
        return (0...@blocks.size).to_a if args.includes?("all")
        numbers = args.compact_map { |a| a.lchop('#').to_i? }
        unless numbers.empty?
          return numbers.map do |n|
            @blocks.index { |b| b.id == n } || raise Pager::CommandError.new("no command ##{n}")
          end
        end
        if @panes.focused.try(&.name) == "output"
          [block_at(@output.content_line) || @blocks.size - 1]
        else
          [@blocks.size - 1]
        end
      end

      # Adds the shell's commands to the output's: those of blocks, `clear`, `history`, and `quit` and `help` that
      # suit the shell, in place of the pager's views of a document.
      private def add_commands : Nil
        table = @output.commands
        # Output is not a document, so the views of one do not apply.
        table.delete("raw")
        table.delete("code")
        folds = Fold.values.map(&.to_s.downcase)
        table << Pager::CommandSpec.new("fold", "[#{folds.join('|')}] [n|all]",
          "fold commands so, or the next way", ->(args : Array(String)) : TUI::Cmd? {
            indices = targets(args)
            mode = args.first?.try { |a| Fold.parse?(a) }
            raise Pager::CommandError.new("unknown fold: #{args.first}") if mode.nil? && args.first?.try(&.[0]?.try(&.letter?)) && args.first != "all"
            fold = mode || next_fold(@blocks[indices.first].fold)
            raise Pager::CommandError.new("commands have no box with --block-height 0") if fold.box? && @block_height <= 0
            fold_blocks(indices, fold, indices.size == 1 ? indices.first : (block_at(@output.content_line) || indices.last))
            nil
          }, choices: folds)
        table << Pager::CommandSpec.new("clear", "", "drop every command but a running one", ->(_args : Array(String)) : TUI::Cmd? {
          clear
          nil
        })
        table << Pager::CommandSpec.new("drop", "[n]", "drop a command", ->(args : Array(String)) : TUI::Cmd? {
          targets(args).sort.reverse_each { |i| drop(i) }
          nil
        })
        table << Pager::CommandSpec.new("rerun", "[n]", "run a command again", ->(args : Array(String)) : TUI::Cmd? {
          @later = run_again(@blocks[targets(args).last])
          nil
        })
        table << Pager::CommandSpec.new("recall", "[n]", "put a command in the prompt", ->(args : Array(String)) : TUI::Cmd? {
          @later = recall(@blocks[targets(args).last])
          nil
        })
        table << Pager::CommandSpec.new("history", "[text]", "list the commands run, or those holding text",
          ->(args : Array(String)) : TUI::Cmd? {
            history_block(args.join(' '))
            nil
          })
        table << Pager::CommandSpec.new("quit", "", "quit, unless a command runs", ->(_args : Array(String)) : TUI::Cmd? {
          if busy?
            @output.message = busy_message
          else
            @later = TUI::QUIT
          end
          nil
        }, aliases: %w(q exit))
        help = table["help"].try(&.run)
        table << Pager::CommandSpec.new("help", "", "show every key and command", ->(args : Array(String)) : TUI::Cmd? {
          help.try(&.call(args))
          @later = @panes.focus(@panes["output"])
          nil
        })
      end

      # Adds a block listing the history entries holding *text*, with their numbers.
      private def history_block(text : String) : Nil
        block = add_block(text.empty? ? "history" : "history #{text}")
        block.slash = true
        @history.each_with_index do |h, i|
          next unless h.includes?(text)
          first, _, rest = h.partition('\n')
          block.output.line("#{(i + 1).to_s.rjust(5)}  #{first}#{rest.empty? ? "" : " …"}")
        end
        block.finish(false)
        settle(block)
        refresh
        tail
      end

      # Sizes the prompt pane to its text, up to `--max-lines` lines, and the hint line.
      private def fit_prompt : TUI::Cmd?
        rows = area.rows.clamp(1, Math.max(@max_lines, 1))
        cmd = @panes.resize_pane(@panes["prompt"], TUI::Size.cells(prompt_rows(rows)))
        resize_job if cmd
        cmd
      end

      # Returns the height of the prompt pane for *rows* lines of text: one more for the hints unless the box shows
      # them.
      private def prompt_rows(rows : Int32) : Int32
        @prompt.hint_line? ? rows + 1 : rows
      end

      private def update_hint : Nil
        hint = if @command_mode
                         "tab complete • enter run • esc back   #{@output.commands.hint(area.value)}"
                       elsif search = @search
                         "history holding \"#{search[0]}\" • ctrl+r older • esc back to it"
                       elsif (term = @panes.focused.try(&.model.as?(Widgets::Terminal)))
                         "keys go to #{term.title} • ctrl+space j prompt • ctrl+space k back"
                       elsif block = running
                         "input goes to #{block.command.lines.first? || ""} • ctrl+c interrupt • ctrl+d end input"
                       else
                         "enter run • alt+enter newline • / commands • esc output • ctrl+d exit"
                       end
        @prompt.hint = hint
        return unless @box.framed?
        @box.caption = @status_style.render(hint)
        @box.heading = Shell.place(@dir)
      end

      private def builtin(line : String, name : String, args : Array(String)) : TUI::Cmd?
        block = add_block(line)
        failure = nil
        case name
        when "cd"
          target = args.first? || @vars["HOME"]? || Path.home.to_s
          target = @vars["OLDPWD"]? || @dir if target == "-"
          target = Path[target].expand(base: @dir, home: true).normalize.to_s
          if Dir.exists?(target)
            @vars["OLDPWD"] = @dir
            @dir = target
            @vars["PWD"] = target
          else
            failure = "cd: #{target}: #{File.exists?(target) ? "not a directory" : "no such directory"}"
          end
        when "export"
          args.each do |arg|
            key, eq, value = arg.partition('=')
            @vars[key] = value unless eq.empty? || key.empty?
          end
        when "unset"
          args.each { |k| @vars.delete(k) }
        end
        block.output.line(failure) if failure
        block.finish(!failure.nil?, failure ? "failed" : nil)
        settle(block)
        refresh
        tail
        nil
      end

      # Whether *line* is one simple command, which builtins handle themselves.
      private def plain?(line : String) : Bool
        !line.matches?(/[;&|<>`$()\n]/)
      end

      private def start(line : String) : TUI::Cmd?
        @jobs += 1
        rect = @panes["output"].rect
        block = add_block(line)
        job = begin
          Gum.with_context(context) { Job.new(@jobs, [@shell, "-c", line], rect.width, Math.max(rect.height - 1, 1)) }
        rescue e : Error
          block.output.line(e.message || "cannot start")
          block.finish(true, "failed")
          settle(block)
          refresh
          return nil
        end
        @job = job
        update_hint
        refresh
        tail
        TUI.batch(read(job), tick(job.id))
      end

      private def read(job : Job) : TUI::Cmd
        id = job.id
        ->{
          text = job.read
          (text ? OutputMsg.new(id, text) : DoneMsg.new(id, job.process.wait)).as(TUI::Msg?)
        }
      end

      private def tick(id : Int32) : TUI::Cmd
        TUI.tick(1.second) { TickMsg.new(id).as(TUI::Msg?) }
      end

      private def finish(msg : DoneMsg) : Nil
        @job.try(&.close)
        @job = nil
        note = Shell.note(msg.status)
        if block = running
          block.finish(!note.nil?, note)
          settle(block)
        end
        update_hint
        refresh
      end

      # Returns the block whose command runs.
      private def running : Block?
        @blocks.reverse_each { |b| return b if b.running? && !b.command.starts_with?('!') }
        nil
      end

      private def add_block(command : String) : Block
        @ids += 1
        block = Block.new(@ids, command, @fold.none? ? Fold::Full : boxed, @limit)
        @blocks << block
        block
      end

      # Gives an ended block the fold `--fold` asks for, unless the user chose one.
      private def settle(block : Block) : Nil
        return if block.folded_by_hand?
        block.fold = case @fold
                     in .auto? then block.failed? ? Fold::Full : boxed
                     in .all?  then boxed
                     in .none? then Fold::Full
                     end
      end

      private def cycle(block : Block) : Nil
        block.fold = next_fold(block.fold)
        block.folded_by_hand = true
      end

      # Returns the fold after *fold*, past `Fold::Box` when output has no box.
      private def next_fold(fold : Fold) : Fold
        fold = fold.succ
        fold.box? && @block_height <= 0 ? fold.succ : fold
      end

      # Returns the fold of long output: a box, or whole when output has no box.
      private def boxed : Fold
        @block_height > 0 ? Fold::Box : Fold::Full
      end

      # Drops the blocks, all but a running one.
      private def clear : Nil
        @blocks.select!(&.running?)
        refresh
      end

      # Shows the blocks in the output pane, dropping the oldest ended ones past `--scrollback` lines.
      private def refresh : Nil
        total = @blocks.sum { |b| b.output.lines.size }
        while total > @limit && @blocks.size > 1 && !@blocks.first.running?
          total -= @blocks.shift.output.lines.size
        end
        @spans.clear
        folds = [] of Range(Int32, Int32)
        lines = [] of String
        @blocks.each_with_index do |block, i|
          lines << "" if i > 0
          head = lines.size
          rows = block.lines
          lines.concat(header(block, rows.size))
          body = lines.size
          lines.concat(rows) unless block.fold.header?
          last = lines.size - 1
          @spans << Span.new(head, body, last)
          folds << (body..last) if block.fold.box? && last >= body && @block_height > 0
        end
        @output.folds = folds
        @output.content = lines.join('\n')
      end

      # Returns the header lines of *block*: a mark, the command and what became of it.
      private def header(block : Block, size : Int32) : Array(String)
        mark = if block.running?
                 @status_style.render("⋯")
               elsif block.failed?
                 FAIL_STYLE.render("✗")
               else
                 OK_STYLE.render("✓")
               end
        details = ["##{block.id}"]
        block.note.try { |n| details << n }
        details << Shell.duration(block.elapsed || Time.instant - block.started) unless block.command.starts_with?('!') && block.running?
        details << "▸ #{size} line#{size == 1 ? "" : "s"}" if block.fold.header? && size > 0
        indent = " " * Ansi.width(@prompt_text)
        lead = block.slash? ? "/" : @prompt_text
        block.command.split('\n').map_with_index do |line, i|
          if i == 0
            "#{mark} #{@command_style.render(lead + line)}  #{@status_style.render(details.join(" · "))}"
          else
            "  #{@command_style.render(indent + line)}"
          end
        end
      end

      # Returns the block whose lines hold content line *line*.
      private def block_at(line : Int32) : Int32?
        return nil if @spans.empty?
        index = @spans.rindex { |s| s.header <= line } || 0
        index
      end

      private def goto_block(index : Int32) : Nil
        span = @spans[index]? || return
        @output.goto_content(span.header)
      end

      # Moves the output's cursor *n* blocks on, back when negative.
      private def jump(n : Int32) : Nil
        return if @spans.empty?
        current = block_at(@output.content_line) || 0
        goto_block((current + n).clamp(0, @spans.size - 1))
      end

      # Moves the output's cursor to the last line, so the view follows what comes.
      private def tail : Nil
        last = @spans.last? || return
        @output.goto_content(last.last)
      end

      private def resize_job : Nil
        job = @job || return
        rect = @panes["output"].rect
        job.pty.resize(Math.max(rect.width, 1), Math.max(rect.height - 1, 1))
      end

      # Walks *entries* *step* entries on from the one shown, back to the text typed past the newest.
      private def browse(entries : Array(String), step : Int32) : Nil
        return if entries.empty?
        at = @browsing
        if at.nil?
          return if step > 0
          @draft = area.value
          at = entries.size
        end
        at += step
        if at >= entries.size
          @browsing = nil
          area.value = @draft
        else
          at = at.clamp(0, entries.size - 1)
          @browsing = at
          area.value = entries[at]
        end
      end

      # Shows the next older history entry holding the text searched for.
      private def search : Nil
        query, from = @search || {area.value, @history.size}
        found = (0...from).reverse_each.find { |i| @history[i].includes?(query) }
        if found
          @search = {query, found}
          area.value = @history[found]
        else
          @search = {query, from}
          @output.message = "no older command holds #{query}"
        end
        update_hint
      end

      private def remember(line : String) : Nil
        return if @history.last? == line
        @history << line
        path = @history_path || return
        Dir.mkdir_p(File.dirname(path))
        File.open(path, "a") { |f| f.puts Shell.history_entry(line) }
      rescue File::Error | IO::Error
      end

      private def load_history : Nil
        path = @history_path || return
        return unless File.file?(path)
        @history = Shell.history_entries(File.read_lines(path)).last(1000)
      rescue File::Error | IO::Error
      end
    end

    # Returns *entry* as history file lines: each line but the last ends in `\`.
    def self.history_entry(entry : String) : String
      entry.split('\n').join("\\\n")
    end

    # Returns the entries the lines of a history file hold, a line ending in `\` going on with the next.
    def self.history_entries(lines : Array(String)) : Array(String)
      entries = [] of String
      current = [] of String
      lines.each do |line|
        if line.ends_with?('\\')
          current << line[0...-1]
        else
          current << line
          entry = current.join('\n')
          entries << entry unless entry.empty?
          current.clear
        end
      end
      entries << current.join('\n') unless current.empty?
      entries
    end
  end
end
