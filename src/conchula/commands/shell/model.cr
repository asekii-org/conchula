module Conchula::Commands::Shell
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

  # What the prompt takes: a command, a command that gets the whole terminal, or a `/` command.
  enum PromptMode
    Shell
    Terminal
    Slash
  end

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
    Complete
  end

  # The scrollback with an inline prompt at its end.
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

    # The keys that switch an empty prompt to another mode.
    MODE_KEYS = {"/" => PromptMode::Slash, "!" => PromptMode::Terminal}

    PROMPT_KEYS = {
      "enter" => PromptAction::Submit, "ctrl+c" => PromptAction::Interrupt, "ctrl+d" => PromptAction::EndInput,
      "ctrl+l" => PromptAction::Clear, "up" => PromptAction::Older, "down" => PromptAction::Newer,
      "pgup" => PromptAction::PageUp, "shift+pgup" => PromptAction::PageUp,
      "pgdown" => PromptAction::PageDown, "shift+pgdown" => PromptAction::PageDown,
      "alt+up" => PromptAction::BlockUp, "alt+down" => PromptAction::BlockDown, "esc" => PromptAction::Output,
      "ctrl+o" => PromptAction::FoldLast, "ctrl+r" => PromptAction::Search, "alt+shift+w" => PromptAction::Wrap,
      "tab" => PromptAction::Complete,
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

    # The exit code of a command that didn't start, as in other shells.
    NOT_STARTED = 127

    # The longest a double click takes.
    DOUBLE_CLICK = 400.milliseconds

    getter panes : TUI::Panes
    getter output : Pager::Model
    getter blocks = [] of Block
    getter job : Job?
    getter history = [] of String
    @spans = [] of Span
    # Output lines without the live prompt appended to them.
    @block_lines = [] of String
    @prompt : Prompt
    @limit : Int32
    @prompt_text : String
    @ids = 0
    # The entry of `#history` the prompt shows while browsing it, and the text typed before
    # with its mode.
    @browsing : Int32? = nil
    @draft = {PromptMode::Shell, ""}
    # The text searched for in the history with `ctrl+r`, the entry found last, and the mode of the text.
    @search : {String, Int32, PromptMode}? = nil
    # The block clicked last, when, and its fold before the click.
    @click : {Int32, Time::Instant, Fold}? = nil
    # A command a key of the output pane starts, which `#update` returns itself so its answers come back here
    # and not to the pane.
    @later : TUI::Cmd? = nil
    # What the prompt takes, and the `/` commands it took.
    @mode = PromptMode::Shell
    @command_history = [] of String
    # The block of each terminal a `!` command runs on, by the terminal's id.
    @terminals = {} of Int32 => Int32
    # Runs the lines and keeps the state they leave: directory, environment, words.
    @interpreter : Interpreter
    # The commands that moved to a terminal pane: its leaf, its terminal and the pseudo-terminal, by the job's id.
    @handoffs = {} of Int32 => {TUI::Leaf, Int32, Term::Pty}
    # The ways to complete the prompt's text that the last tab found, or nil after any other key.
    @offers : Array(String)? = nil
    # Whether keys edit the prompt at the end of the output or navigate the output.
    @at_prompt = true
    # Whether a mouse drag belongs to the prompt even after it leaves its rows.
    @prompt_mouse = false
    # The exit code and the time of the command that ended last.
    @last = {0, Time::Span.zero}
    # The branch checked out in a directory, or nil when it has to be looked up again.
    @branch : {String, String?}? = nil

    @highlight : Style? = nil

    def initialize(*, @shell : String, prompt : String, @prompt_style : Style, @placeholder : String,
                   @command_style : Style, @status_style : Style, @history_path : String?, scrollback : Int32,
                   @match_style : Style, @match_highlight_style : Style, @max_lines : Int32 = 10,
                   @block_height : Int32 = 15, @fold : FoldPolicy = FoldPolicy::Auto,
                   @border : Border = Border::NONE, @border_style : Style = Style.new,
                   interpreter : Interpreter? = nil)
      @interpreter = interpreter || Interpreter.new(@shell, Conchula.context.dir || Dir.current,
        Conchula.context.vars.try(&.dup) || ENV.to_h)
      @limit = Math.max(scrollback, 1)
      @prompt_text = prompt
      @output = Pager::Model.new(Widgets::Viewport.new(0), "", Pager.renderer(""),
        match_style: match_style, match_highlight_style: match_highlight_style)
      area = Widgets::TextArea.new
      area.prompt = prompt
      area.prompt_past_end = false
      area.show_line_numbers = false
      area.placeholder = @placeholder
      area.styles = Widgets::TextArea::Styles.new(cursor_line: Style.new, end_of_buffer: Style.new,
        prompt: prompt_style)
      area.insert_newline = NewLine.binding
      @prompt = Prompt.new(area)
      @box = TUI.column(
        TUI.pane("output", @output, TUI::Size.fill(min: 1), closable: false, foldable: false), frame: @border)
      @box.frame_style = @border_style
      @panes = TUI::Panes.new(@box)
      @panes.divider_style = @border_style unless @border.none?
      @panes.on_quit { |leaf, interrupted| pane_quit(leaf, interrupted) }
      @output.footer_keys = FOOTER
      @output.footer_override = -> { prompt_footer }
      @output.fold_height = Math.max(@block_height, 0)
      @output.extra_help = [{"Blocks", OUTPUT_KEYS.map { |k| {k.label, k.help} } + OBJECT_HELP},
                            {"Splits", Splits::HELP}]
      keys = {} of String => Proc(Int32, TUI::Cmd?)
      OUTPUT_KEYS.each do |k|
        action = k.action
        k.keys.each { |name| keys[name] = ->(n : Int32) { output_key(action, n).as(TUI::Cmd?) } }
      end
      @output.extra_keys = keys
      @output.extra_objects = {'o' => ->(inner : Bool) { object(inner) }}
      add_commands
      load_history
      focus_prompt
      update_hint
      draw
    end

    def init : TUI::Cmd?
      @interpreter.load
      @panes.init
    end

    # Returns a new shell with the options of this one, which starts from its directory, variables, aliases and
    # functions.
    def fork : Model
      Model.new(shell: @shell, prompt: @prompt_text, prompt_style: @prompt_style, placeholder: @placeholder,
        command_style: @command_style, status_style: @status_style, history_path: @history_path, scrollback: @limit,
        match_style: @match_style, match_highlight_style: @match_highlight_style, max_lines: @max_lines,
        block_height: @block_height, fold: @fold, border: @border, border_style: @border_style,
        interpreter: @interpreter.fork)
    end

    def focused=(value : Bool)
      unless value
        @prompt.focused = false
        @panes.focused.try(&.focused = false)
        return
      end
      if (leaf = @panes.focused) && leaf.model.is_a?(Widgets::Terminal)
        leaf.focused = true
      elsif @at_prompt
        focus_prompt
      else
        @output.focused = true
      end
    end

    # Returns whether a pane key moves between the inline prompt and a full-screen terminal.
    def terminal_neighbour?(direction : Int32) : Bool
      focused = @panes.focused || return false
      return focused.model.is_a?(Widgets::Terminal) if direction > 0
      focused == @panes["output"] && @panes.leaves.any? { |leaf| leaf.model.is_a?(Widgets::Terminal) }
    end

    # Shows why the shell can't be closed now and returns true, if a command runs.
    def refuse_close? : Bool
      return false unless busy?
      @output.message = busy_message
      true
    end

    # Ends what the shell keeps between commands.
    def close : Nil
      @interpreter.close
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      cmd = handle(msg)
      later, @later = @later, nil
      fit_prompt
      update_hint
      draw
      TUI.batch(cmd, later)
    end

    private def handle(msg : TUI::Msg) : TUI::Cmd?
      case msg
      when OutputMsg
        output(msg)
      when DoneMsg
        done(msg)
      when TickMsg
        job = @job
        return nil unless job && job.id == msg.job
        return promote(job) if job.interactive?
        refresh
        tick(msg.job)
      when ProbeMsg
        job = @job
        return nil unless job && job.id == msg.job
        job.probing = false
        settle_output(job)
      when TUI::ResizeMsg
        cmd = @panes.update(msg)
        resize_job
        cmd
      when TUI::KeyMsg
        terminal_key(msg) || key(msg) || prompt_input(msg) || TUI.batch(@panes.update(msg), fit_prompt)
      when TUI::MouseMsg
        click(msg) || mouse(msg) || TUI.batch(@panes.update(msg), fit_prompt)
      when TUI::PaneMsg, TUI::DragMsg, TUI::DragGestureMsg, TUI::DropDataMsg, TUI::DragEndMsg
        # The panes know whom these are for, also while the prompt has the focus.
        TUI.batch(@panes.update(msg), fit_prompt)
      else
        if @at_prompt && @panes.focused == @panes["output"]
          TUI.batch(@prompt.update(msg), fit_prompt)
        else
          TUI.batch(@panes.update(msg), fit_prompt)
        end
      end
    end

    # Whether the shell draws a frame around itself.
    def framed? : Bool
      @box.framed?
    end

    # Draws the frame in *style*, or in its own with nil.
    def highlight=(style : Style?) : Nil
      @highlight = style
      @box.frame_style = style || @border_style
      @panes.divider_style = style || @border_style unless @border.none?
      update_hint
    end

    def view : String
      @panes.view
    end

    def pointer_shape(x : Int32, y : Int32) : VTUtil::PointerShape
      return VTUtil::PointerShape::Pointer if header_at(x, y)
      return VTUtil::PointerShape::Text if prompt_row(x, y)
      @panes.pointer_shape(x, y)
    end

    def text_cursor : TUI::TextCursor?
      # The prompt draws its own cursor.
      return nil if @at_prompt && @panes.focused == @panes["output"]
      @panes.text_cursor
    end

    # Returns the index of the block whose heading is drawn at a cell.
    private def header_at(x : Int32, y : Int32) : Int32?
      output = @panes["output"]
      rect = output.rect
      return nil unless rect.contains?(x, y) && @panes.visible.includes?(output)
      line = @output.content_line_at(y - rect.y) || return nil
      index = block_at(line) || return nil
      index if line < @spans[index].body
    end

    getter? at_prompt

    # Returns the prompt's text area.
    def area : Widgets::TextArea
      @prompt.area
    end

    # Runs *line*: a builtin, `!` and a command that gets the whole terminal, or a command whose output its
    # block shows.
    def submit(line : String) : TUI::Cmd?
      @output.message = nil
      line = line.strip
      return nil if line.empty? || line == "!"
      remember(line)
      if line.starts_with?('!')
        rest = line[1..].strip
        return terminal(add_block(line, :terminal), rest)
      end
      args = begin
        Process.parse_arguments_posix(line)
      rescue ArgumentError
        [] of String
      end
      case line
      when "exit", "logout"
        return quit
      when "clear"
        clear
        return true_cmd
      end
      # A shell that hands its state on runs these itself.
      if !@interpreter.dialect.stateful? && (name = args.first?) && BUILTINS.includes?(name) && plain?(line)
        return builtin(line, name, args[1..])
      end
      start(line)
    end

    # Moves between a full-screen terminal and the inline prompt after the pane prefix.
    private def terminal_key(msg : TUI::KeyMsg) : TUI::Cmd?
      return nil unless @panes.pending?
      name = msg.key.to_s
      return nil unless name == "j" || name == "k"
      focused = @panes.focused || return nil
      if name == "j" && focused.model.is_a?(Widgets::Terminal)
        return TUI.batch(@panes.update(msg), focus_prompt, true_cmd)
      end
      return nil unless name == "k" && focused == @panes["output"]
      term = @panes.leaves.reverse.find { |leaf| leaf.model.is_a?(Widgets::Terminal) } || return nil
      cmd = @panes.update(msg)
      @prompt.focused = false
      @output.focused = false
      TUI.batch(cmd, @panes.focus(term), true_cmd)
    end

    # Handles a key for the prompt, or returns nil to pass it on.
    private def key(msg : TUI::KeyMsg) : TUI::Cmd?
      return nil if @panes.pending? || !@at_prompt || @panes.focused != @panes["output"]
      name = msg.key.to_s
      @offers = nil
      if (search = @search) && name != "ctrl+r"
        @search = nil
        if name == "esc"
          show(search[2], search[0])
          return TUI.batch(true_cmd, fit_prompt)
        end
      end
      # Undo and redo leave the entry browsed to, so browsing starts over from the text they bring back.
      @browsing = nil if Widgets::TextArea::UNDO === msg || Widgets::TextArea::REDO === msg
      return command_key(name) if @mode.slash?
      if @mode.terminal? && leaves_terminal?(name)
        switch(:shell)
        return TUI.batch(true_cmd, fit_prompt)
      end
      # While a command runs the prompt is its input, so a / or ! goes to it.
      if @mode.shell? && area.value.empty? && @job.nil? && (mode = MODE_KEYS[name]?)
        switch(mode)
        return true_cmd
      end
      action = PROMPT_KEYS[name]? || return nil
      prompt_key(action, msg)
    end

    # Sends editing keys to the inline prompt; shell keys are handled first.
    private def prompt_input(msg : TUI::KeyMsg) : TUI::Cmd?
      return nil if msg.key.to_s == TUI::Panes::PREFIX
      return nil unless @at_prompt && !@panes.pending? && @panes.focused == @panes["output"]
      TUI.batch(@prompt.update(msg), true_cmd)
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
        if unfinished?(text) && !text.ends_with?('\n')
          return TUI.batch(area.update(TUI::KeyMsg.new(TUI::Key.new("j", ctrl: true))), fit_prompt, true_cmd)
        end
        text = "!#{text}" if @mode.terminal?
        switch(:shell)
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
      in .complete?
        complete(area.text_before) unless job
        TUI.batch(true_cmd, fit_prompt)
      end
    end

    # Completes the word at the end of *text*, what the prompt's cursor follows.
    private def complete(text : String) : Nil
      found = Completion.of(text, area.char_after, dir: @interpreter.dir, vars: @interpreter.vars,
        words: @interpreter.words, grammar: @interpreter.dialect.grammar)
      area.insert(found.insert) unless found.insert.empty?
      @offers = found.candidates if found.candidates.size > 1 || (found.insert.empty? && found.candidates.empty?)
    end

    private def unfinished?(text : String) : Bool
      Shell.incomplete?(text, @interpreter.dialect.grammar)
    end

    # Runs a key of the output pane; what it starts waits in `@later`.
    private def output_key(action : OutputAction, count : Int32) : Nil
      n = Math.max(count, 1)
      case action
      in .prompt?
        @later = focus_prompt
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
      index = header_at(msg.x, msg.y) || return nil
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

    # Routes mouse events on the live prompt to its text area.
    private def mouse(msg : TUI::MouseMsg) : TUI::Cmd?
      output = @panes["output"]
      unless @panes.visible.includes?(output)
        @prompt_mouse = false
        return nil
      end
      rect = output.rect
      if @prompt_mouse
        @prompt_mouse = false if msg.release?
        line = @output.content_line_at(msg.y - rect.y)
        row = line ? line - @block_lines.size : (msg.y >= rect.bottom ? area.height - 1 : 0)
        row = row.clamp(0, area.height - 1)
        return TUI.batch(@prompt.update(msg.at(msg.x - rect.x, row)), true_cmd)
      end
      row = prompt_row(msg.x, msg.y)
      unless row
        to_output if @at_prompt && msg.press?
        return nil
      end
      @prompt_mouse = msg.press? && msg.button.left?
      TUI.batch(focus_prompt, @prompt.update(msg.at(msg.x - rect.x, row)), true_cmd)
    end

    # Returns the prompt-local row at a screen cell, or nil outside the visible prompt.
    private def prompt_row(x : Int32, y : Int32) : Int32?
      output = @panes["output"]
      return nil unless @panes.visible.includes?(output)
      rect = output.rect
      return nil unless rect.contains?(x, y)
      line = @output.content_line_at(y - rect.y) || return nil
      row = line - @block_lines.size
      0 <= row < area.height ? row : nil
    end

    # A command that does nothing, which tells `#update` the key is handled.
    private def true_cmd : TUI::Cmd
      -> { nil.as(TUI::Msg?) }
    end

    private def pane_quit(leaf : TUI::Leaf, interrupted : Bool) : TUI::Cmd?
      if (term = leaf.model.as?(Widgets::Terminal)) && (id = @terminals.delete(term.id))
        if block = @blocks.find { |b| b.id == id }
          status = term.status
          text = term.text
          block.output << text + "\n" unless text.empty?
          block.finish(status ? Shell.code(status) : 0, status.try { |s| Shell.note(s) })
          settle(block)
        end
        term.close
        @interpreter.finish(id)
        @handoffs.reject! { |_, handoff| handoff[1] == term.id }
        cmd = @panes.close(leaf)
        refresh
        return TUI.batch(cmd, focus_prompt, tail)
      end
      if leaf.name == "output" && !interrupted
        return quit
      end
      focus_prompt
    end

    # Returns whether a command runs, at the prompt or on a terminal.
    def busy? : Bool
      !@job.nil? || !@terminals.empty?
    end

    private def busy_message : String
      @job ? "a command is still running: ctrl+c interrupts it" : "a program is still open: ctrl+space k goes to it"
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
        argv = @interpreter.argv(block.id, command)
        notice(block)
        Conchula.with_context(@interpreter.context(Conchula.context)) do
          Widgets::Terminal.new(argv, rect.width, rect.height)
        end
      rescue e : Error
        @interpreter.finish(block.id)
        block.finish(NOT_STARTED, e.message)
        settle(block)
        refresh
        return tail
      end
      cover(block, term, command)
    end

    # Shows *term*, which runs *command* for *block*, over the output.
    private def cover(block : Block, term : Widgets::Terminal, command : String) : TUI::Cmd?
      term.label = command
      @terminals[term.id] = block.id
      TUI.batch(@panes.cover(TUI.pane("term #{block.id}", term), @panes["output"]), tail)
    end

    private def to_output : TUI::Cmd?
      goto_block(@blocks.size - 1) unless @blocks.empty?
      @at_prompt = false
      @prompt.focused = false
      @output.focused = true
      @panes.focus(@panes["output"]) || true_cmd
    end

    # Puts the live prompt at the end of the output and gives it the keys.
    private def focus_prompt : TUI::Cmd?
      cmd = @panes.focus(@panes["output"])
      @at_prompt = true
      @prompt.focused = true
      @output.focused = false
      prompt_tail
      cmd
    end

    # Puts the command of *block* in the prompt, in the mode it was typed in.
    private def recall(block : Block) : TUI::Cmd?
      @browsing = nil
      block.slash? ? show(:slash, block.command) : show_line(block.command)
      TUI.batch(focus_prompt, fit_prompt, true_cmd)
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

    # Switches the prompt to *mode* and empties it.
    private def switch(mode : PromptMode) : Nil
      @mode = mode
      @browsing = nil
      area.prompt = case mode
                    in .shell?    then @prompt_text
                    in .terminal? then "!".ljust(Ansi.width(@prompt_text))
                    in .slash?    then "/".ljust(Ansi.width(@prompt_text))
                    end
      area.value = ""
    end

    # Shows *text* in the prompt in *mode*, staying at the history entry browsed to.
    private def show(mode : PromptMode, text : String) : Nil
      # Undo must not bring the text of one mode into another, so only a mode change drops the steps.
      return area.replace(text) if @mode == mode
      browsing = @browsing
      switch(mode)
      @browsing = browsing
      area.value = text
    end

    # Shows the shell line *line* in the prompt, one that starts with `!` in terminal mode.
    private def show_line(line : String) : Nil
      line.starts_with?('!') ? show(:terminal, line[1..].lstrip) : show(:shell, line)
    end

    # Whether the key *name* takes the prompt out of terminal mode.
    private def leaves_terminal?(name : String) : Bool
      case name
      when "esc"       then true
      when "ctrl+c"    then @job.nil?
      when "backspace" then area.value.empty?
      else                  false
      end
    end

    # Handles a key while the prompt takes a `/` command, or returns nil to let the prompt type it.
    private def command_key(name : String) : TUI::Cmd?
      case name
      when "enter", "shift+enter"
        line = area.value.strip
        switch(:shell)
        return TUI.batch(true_cmd, fit_prompt) if line.empty?
        @command_history << line unless @command_history.last? == line
        TUI.batch(run_command(line), fit_prompt, true_cmd)
      when "esc", "ctrl+c"
        switch(:shell)
        TUI.batch(true_cmd, fit_prompt)
      when "backspace"
        return nil unless area.value.empty?
        switch(:shell)
        true_cmd
      when "/"
        return nil unless area.value.empty?
        switch(:shell)
        area.value = "/"
        true_cmd
      when "tab"
        name = area.value.split(limit: 2).first? || ""
        if @output.commands.specs.any?(&.name.starts_with?(name))
          area.replace(@output.commands.complete(area.value))
        else
          complete("/#{area.text_before}")
        end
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
      name = line.split(limit: 2).first? || ""
      message = e.message
      if @output.commands[name].nil? && !name.empty?
        return submit("/#{line}") if File.exists?("/#{name}")
        message = "#{message} (// starts a command with a path)" if name.includes?('/')
      end
      @output.message = message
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
      unless @at_prompt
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
      table << Pager::CommandSpec.new("split", "[right|down]", "open another shell beside this one", ->(args : Array(String)) : TUI::Cmd? {
        axis = case args.first? || "right"
               when "right" then TUI::Axis::Row
               when "down"  then TUI::Axis::Column
               else              raise Pager::CommandError.new("split takes right or down")
               end
        @later = -> { SplitMsg.new(axis).as(TUI::Msg?) }
        nil
      }, choices: %w(right down))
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
        @later = to_output
        nil
      })
    end

    # Adds a block listing the history entries holding *text*, with their numbers.
    private def history_block(text : String) : Nil
      block = add_block(text.empty? ? "history" : "history #{text}", :slash)
      @history.each_with_index do |h, i|
        next unless h.includes?(text)
        first, _, rest = h.partition('\n')
        block.output.line("#{(i + 1).to_s.rjust(5)}  #{first}#{rest.empty? ? "" : " …"}")
      end
      block.finish(0)
      settle(block)
      refresh
      tail
    end

    # Sizes the live prompt to its text, up to `--max-lines` rows.
    private def fit_prompt : TUI::Cmd?
      rect = @panes["output"].rect
      area.width = rect.width
      area.height = area.rows.clamp(1, Math.max(@max_lines, 1))
      nil
    end

    # Appends the prompt to the output, making it part of the scrollback.
    private def draw : Nil
      lines = @block_lines.dup
      prompt = @prompt.area.view
      lines.concat(prompt.lines)
      text = lines.join('\n')
      return if @output.content == text
      @output.content = text
      prompt_tail if @at_prompt
    end

    # Returns the unframed shell's status and prompt hints for the pager footer.
    private def prompt_footer : String?
      return nil unless @at_prompt && !@box.framed?
      hint = Widgets::StatusLine::Segment.new(@prompt.hint, @status_style, Int32::MAX)
      width = @panes["output"].rect.width
      Widgets::StatusLine.new(left: [hint], right: @prompt.status).view(width > 0 ? width : nil)
    end

    private def update_hint : Nil
      hint = if offers = @offers
               offers.empty? ? "no matches" : offers.join("  ")
             elsif @mode.slash?
               "tab complete • enter run • esc back   #{command_hint(area.value)}"
             elsif search = @search
               "history holding \"#{search[0]}\" • ctrl+r older • esc back to it"
             elsif (term = @panes.focused.try(&.model.as?(Widgets::Terminal)))
               "keys go to #{term.title} • ctrl+space j prompt • ctrl+space k back"
             elsif block = running
               "input goes to #{block.command.lines.first? || ""} • ctrl+c interrupt • ctrl+d end input"
             elsif area.value.includes?('\n') && unfinished?(area.value)
               "unfinished: enter on an empty line runs it • ctrl+c drops it"
             elsif @mode.terminal?
               "runs full screen • enter run • tab complete • esc back"
             elsif !area.value.empty?
               "enter run • #{area.insert_newline.help_key} new line • tab complete • esc output • ctrl+c clear"
             else
               "enter run • tab complete • / commands • ! full screen • esc output • ctrl+d exit"
             end
      @prompt.hint = hint
      status = status_line
      unless @box.framed?
        @prompt.status = status.left + status.right
        return
      end
      @box.caption = @status_style.render(hint)
      status.fill = @border.top
      status.fill_style = @highlight || @border_style
      # The corners, a cell of the border and a space are on each side of the heading.
      width = @box.rect.width - 6
      @box.heading = status.view(width > 0 ? width : nil)
    end

    private def status_line : Widgets::StatusLine
      dir = @interpreter.dir
      known = @branch
      known = @branch = {dir, StatusCommand.branch(dir)} unless known && known[0] == dir
      code, time = @last
      StatusCommand.line(dir, known[1], code, time, pills: true)
    end

    # A path typed as a line starts with the `/` that opened the commands.
    private def command_hint(text : String) : String
      name = text.split(limit: 2).first? || ""
      return @output.commands.hint(text) if @output.commands.specs.any?(&.name.starts_with?(name))
      File.exists?("/#{name}") ? "runs /#{name}" : @output.commands.hint(text)
    end

    private def builtin(line : String, name : String, args : Array(String)) : TUI::Cmd?
      block = add_block(line)
      failure = nil
      vars = @interpreter.vars
      dir = @interpreter.dir
      case name
      when "cd"
        target = args.first? || vars["HOME"]? || Path.home.to_s
        target = vars["OLDPWD"]? || dir if target == "-"
        target = Path[target].expand(base: dir, home: true).normalize.to_s
        if Dir.exists?(target)
          vars["OLDPWD"] = dir
          @interpreter.dir = target
          vars["PWD"] = target
        else
          failure = "cd: #{target}: #{File.exists?(target) ? "not a directory" : "no such directory"}"
        end
      when "export"
        args.each do |arg|
          key, eq, value = arg.partition('=')
          vars[key] = value unless eq.empty? || key.empty?
        end
      when "unset"
        args.each { |k| vars.delete(k) }
      end
      block.output.line(failure) if failure
      block.finish(failure ? 1 : 0, failure ? "failed" : nil)
      settle(block)
      refresh
      tail
      nil
    end

    # Whether *line* is one simple command, which builtins handle themselves.
    private def plain?(line : String) : Bool
      !line.matches?(/[;&|<>`$()\n]/)
    end

    private def notice(block : Block) : Nil
      @interpreter.take_notice.try { |text| block.output.line(@status_style.render(text)) }
    end

    private def start(line : String) : TUI::Cmd?
      rect = @panes["output"].rect
      block = add_block(line)
      job = begin
        argv = @interpreter.argv(block.id, line)
        notice(block)
        Conchula.with_context(@interpreter.context(Conchula.context)) do
          Job.new(block.id, argv, rect.width, Math.max(rect.height - 1, 1))
        end
      rescue e : Error
        @interpreter.finish(block.id)
        block.output.line(e.message || "cannot start")
        block.finish(NOT_STARTED, "failed")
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
      -> {
        text = job.read
        (text ? OutputMsg.new(id, text) : DoneMsg.new(id, job.pty.wait)).as(TUI::Msg?)
      }
    end

    private def tick(id : Int32) : TUI::Cmd
      TUI.tick(1.second) { TickMsg.new(id).as(TUI::Msg?) }
    end

    # Takes in output of the running command, or passes it to the terminal pane the command moved to.
    private def output(msg : OutputMsg) : TUI::Cmd?
      if handoff = @handoffs.delete(msg.job)
        leaf, id, pty = handoff
        bytes = IO::Memory.new
        bytes << msg.text
        bytes.write(pty.take_carry)
        # The terminal reads on by itself from here.
        return @panes.deliver(leaf, Widgets::Terminal::OutputMsg.new(id, bytes.to_slice))
      end
      job = @job
      return nil unless job && job.id == msg.job
      job.hold(msg.text)
      TUI.batch(read(job), settle_output(job))
    end

    private def done(msg : DoneMsg) : TUI::Cmd?
      if handoff = @handoffs.delete(msg.job)
        return @panes.deliver(handoff[0], Widgets::Terminal::ExitMsg.new(handoff[1], msg.status))
      end
      finish(msg) if @job.try(&.id) == msg.job
      nil
    end

    # Shows what *job* wrote, unless it reads keys itself: then it moves to a terminal pane once that lasts.
    private def settle_output(job : Job) : TUI::Cmd?
      return promote(job) if job.interactive?
      if job.raw?
        return nil if job.probing?
        job.probing = true
        id = job.id
        return TUI.tick(100.milliseconds) { ProbeMsg.new(id).as(TUI::Msg?) }
      end
      flush(job)
      refresh
      nil
    end

    private def flush(job : Job) : Nil
      held = job.take_held
      running.try(&.output.<<(held)) unless held.empty?
    end

    # Moves *job* to a terminal pane over the output, for a program that draws the screen or reads keys itself.
    private def promote(job : Job) : TUI::Cmd?
      block = running || return nil
      rect = @panes["output"].rect
      seed = block.output.take_partial + job.take_held
      term = Widgets::Terminal.new([@shell, "-c", block.command], job.pty, job.process, rect.width, rect.height,
        seed: seed.to_slice)
      @job = nil
      block.kind = :terminal
      cmd = cover(block, term, block.command)
      leaf = @panes["term #{block.id}"]
      @handoffs[job.id] = {leaf, term.id, job.pty}
      refresh
      TUI.batch(cmd, fit_prompt)
    end

    private def finish(msg : DoneMsg) : Nil
      if job = @job
        flush(job)
        job.close
      end
      @job = nil
      @interpreter.finish(msg.job)
      if block = running
        block.finish(Shell.code(msg.status), Shell.note(msg.status))
        settle(block)
      end
      refresh
    end

    # Returns the block whose command runs.
    private def running : Block?
      @blocks.reverse_each { |b| return b if b.running? && !b.terminal? }
      nil
    end

    private def add_block(command : String, kind : Block::Kind = :shell) : Block
      @ids += 1
      block = Block.new(@ids, command, @fold.none? ? Fold::Full : boxed, @limit, kind)
      @blocks << block
      block
    end

    # Takes note of how an ended block went, and gives it the fold `--fold` asks for unless the user chose one.
    private def settle(block : Block) : Nil
      @last = {block.code || 0, block.elapsed || Time::Span.zero} unless block.slash?
      @branch = nil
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
      @block_lines = lines
      draw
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
      details << Shell.duration(block.elapsed || Time.instant - block.started) unless block.terminal? && block.running?
      details << "▸ #{size} line#{size == 1 ? "" : "s"}" if block.fold.header? && size > 0
      indent = " " * Ansi.width(@prompt_text)
      lead = if block.slash?
               "/"
             elsif block.command.starts_with?('!')
               ""
             else
               @prompt_text
             end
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
      return prompt_tail if @at_prompt
      last = @spans.last? || return
      @output.goto_content(last.last)
    end

    # Brings the end of the inline prompt into view.
    private def prompt_tail : Nil
      if last = @spans.last?
        @output.goto_content(last.last)
      end
      @output.reveal_content(@block_lines.size + area.height - 1)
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
        @draft = {@mode, area.value}
        at = entries.size
      end
      at += step
      if at >= entries.size
        @browsing = nil
        show(*@draft)
      else
        at = at.clamp(0, entries.size - 1)
        @browsing = at
        @mode.slash? ? show(:slash, entries[at]) : show_line(entries[at])
      end
    end

    # Shows the next older history entry holding the text searched for.
    private def search : Nil
      query, from, mode = @search || {area.value, @history.size, @mode}
      found = (0...from).reverse_each.find { |i| @history[i].includes?(query) }
      if found
        @search = {query, found, mode}
        show_line(@history[found])
      else
        @search = {query, from, mode}
        @output.message = "no older command holds #{query}"
      end
    end

    private def remember(line : String) : Nil
      return if @history.last? == line
      @history << line
      path = @history_path || return
      Dir.mkdir_p(File.dirname(path))
      File.open(path, "a", perm: 0o600) do |f|
        restrict(f)
        f.puts Shell.history_entry(line)
      end
    rescue File::Error | IO::Error
    end

    # Takes access to *file* from other users, as commands can hold secrets. A device such as `/dev/null` and
    # a file of another owner stay as they are.
    private def restrict(file : File) : Nil
      info = file.info
      file.chmod(0o600) if info.file? && info.permissions.value & 0o077 != 0
    rescue File::Error
    end

    private def load_history : Nil
      path = @history_path || return
      return unless File.file?(path)
      @history = Shell.history_entries(File.read_lines(path)).last(1000)
    rescue File::Error | IO::Error
    end
  end
end
