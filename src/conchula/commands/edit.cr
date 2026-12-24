require "calamus"
require "./help_pane"

module Conchula::Commands
  # `conchula edit`: edits a file full screen with Kakoune's keys.
  #
  # A file that does not exist is created by the first save. `ctrl+s` saves, `ctrl+q` quits and `f1` lists every key.
  # Quitting with unsaved changes, and saving over a file that changed on disk, ask first.
  module Edit
    def self.run(v : CLI::Values) : Nil
      model = Model.new(v.string("file"), show_line_numbers: v.bool("show-line-numbers"),
        soft_wrap: v.bool("soft-wrap"), show_help: v.bool("show-help"))
      TUI::Program.new(model, alt_screen: true, mouse: true, drag: true).run
    end

    class Model < TUI::Model
      SAVE  = Widgets::Binding.new(%w(ctrl+s), "ctrl+s", "save")
      QUIT  = Widgets::Binding.new(%w(ctrl+q), "ctrl+q", "quit")
      ABORT = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "abort")
      KEYS  = Widgets::Binding.new(%w(f1), "f1", "keys")

      SAVE_CHANGES = Widgets::Binding.new(%w(s y ctrl+s), "s", "save")
      DISCARD      = Widgets::Binding.new(%w(d n), "d", "discard")
      OVERWRITE    = Widgets::Binding.new(%w(o), "o", "overwrite")
      RELOAD       = Widgets::Binding.new(%w(r), "r", "reload")
      CANCEL       = Widgets::Binding.new(%w(esc), "esc", "cancel")

      # Keys the command takes before the editor sees them.
      COMMANDS = [SAVE, QUIT, ABORT, KEYS]

      # A question the footer asks, which takes every key until answered.
      enum Question
        Unsaved
        Changed

        def choices : Array(Widgets::Binding)
          case self
          in Unsaved then [SAVE_CHANGES, DISCARD, CANCEL]
          in Changed then [OVERWRITE, RELOAD, CANCEL]
          end
        end
      end

      getter editor : Widgets::Editor

      @question : Question?
      @error : String?
      # Whether answering the open question ends the program.
      @leaving = false
      @quitting = false
      @width = 80
      @height = 24

      # Raises `Error` when the file at *path* cannot be read.
      def initialize(path : String, *, show_line_numbers : Bool = true, soft_wrap : Bool = true,
                     @show_help : Bool = true)
        @name = File.basename(path)
        @editor = open(path)
        @editor.show_line_numbers = show_line_numbers
        @editor.soft_wrap = soft_wrap
        @help = Widgets::Help.new
        @help_pane = HelpPane.new
        fit
      end

      def init : TUI::Cmd?
        @editor.focus
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        cmd = case msg
              when TUI::ResizeMsg
                @width = msg.width
                @height = msg.height
                nil
              when TUI::KeyMsg
                key(msg)
              when TUI::MouseMsg, TUI::PasteMsg
                @editor.update(msg) unless @question || @help_pane.open?
              else
                @editor.update(msg)
              end
        fit
        cmd
      end

      def view : String
        return "" if @quitting
        base = if !footer?
                 @editor.view
               elsif @height < 2
                 footer
               else
                 "#{@editor.view}\n#{footer}"
               end
        return base unless @help_pane.open?
        @help_pane.view(base, sections, [] of HelpPane::Section, @width, @height)
      end

      private def key(msg : TUI::KeyMsg) : TUI::Cmd?
        @error = nil
        if question = @question
          return answer(question, msg)
        elsif @help_pane.open? && !(ABORT === msg)
          @help_pane.update(msg, @height)
          return
        end

        case msg
        when SAVE  then save
        when QUIT  then leave(TUI::QUIT)
        when ABORT then leave(TUI::INTERRUPT)
        when KEYS
          @help_pane.open
          nil
        else
          @editor.update(msg)
        end
      end

      private def answer(question : Question, msg : TUI::KeyMsg) : TUI::Cmd?
        return finish(TUI::INTERRUPT) if ABORT === msg
        return unless question.choices.any?(&.matches?(msg))

        @question = nil
        case msg
        when SAVE_CHANGES then save
        when DISCARD      then finish(TUI::QUIT)
        when OVERWRITE    then write
        when RELOAD       then reload
        else                   stay
        end
      end

      # Ends the program with *cmd*, or asks first when that would lose text.
      private def leave(cmd : TUI::Cmd) : TUI::Cmd?
        return finish(cmd) unless @editor.modified?
        @leaving = true
        @question = Question::Unsaved
        nil
      end

      private def finish(cmd : TUI::Cmd) : TUI::Cmd
        @quitting = true
        cmd
      end

      private def stay : TUI::Cmd?
        @leaving = false
        nil
      end

      private def save : TUI::Cmd?
        attempt("save") do
          if buffer.changed_on_disk?
            @question = Question::Changed
            next
          end
          write
        end
      end

      private def write : TUI::Cmd?
        attempt("save") do
          buffer.save
          @editor.mark_saved
          next finish(TUI::QUIT) if @leaving
        end
      end

      # Takes the text on disk, which undo turns back into the edited one.
      private def reload : TUI::Cmd?
        attempt("reload") do
          @editor.session.run(Calamus::Actions::ExitInsert.new) if @editor.inserting?
          buffer.reload
          stay
        end
      end

      # Runs the block, showing in the footer that it was unable to *action* the
      # file when that fails, and keeping the program open.
      private def attempt(action : String, & : -> TUI::Cmd?) : TUI::Cmd?
        yield
      rescue e : IO::Error | Calamus::ReadOnlyError
        @error = "unable to #{action} #{@name}: #{Edit.reason(e)}"
        stay
      end

      private def buffer : Calamus::Buffer
        @editor.session.buffer
      end

      private def open(path : String) : Widgets::Editor
        Widgets::Editor.open(Conchula.context.path(path))
      rescue e : IO::Error | Calamus::BufferError
        raise Error.new("unable to read #{path}: #{Edit.reason(e)}")
      end

      # Questions and errors always show; the keys give way to the text on a
      # screen too low for both.
      private def footer? : Bool
        !@question.nil? || !@error.nil? || (@show_help && @height >= 3)
      end

      # Gives the editor the rows the footer leaves, without its status line
      # when only one is left.
      private def fit : Nil
        height = Math.max(footer? ? @height - 1 : @height, 1)
        @editor.show_status = height >= 2
        @editor.width = @width unless @editor.width == @width
        @editor.height = height unless @editor.height == height
      end

      private def footer : String
        if question = @question
          text = question.unsaved? ? "Save changes to #{@name}?" : "#{@name} changed on disk."
          prompt = Style.new.foreground("212").inline.render(text) + " "
          @help.width = Math.max(@width - Ansi.width(prompt), 1)
          Ansi.truncate(prompt + @help.short_view(question.choices), @width, "…")
        elsif error = @error
          Ansi.truncate(Style.new.foreground("203").inline.render(error), @width, "…")
        else
          @help.width = @width
          Ansi.truncate(@help.short_view([SAVE, QUIT, KEYS]), @width, "…")
        end
      end

      private def sections : Array(HelpPane::Section)
        file = {"File", [SAVE, QUIT, ABORT].map { |binding| {binding.help_key, binding.help_desc} }}
        [file] + @editor.keymap.sections.map do |section|
          entries = section.entries.reject { |entry| entry.label.empty? || taken?(entry.keys) }
          {section.title, entries.map { |entry| {entry.label, entry.help} }}
        end
      end

      # Returns whether the command takes all *keys* before the editor.
      private def taken?(keys : Array(String)) : Bool
        keys.all? { |key| COMMANDS.any?(&.keys.includes?(key)) }
      end
    end

    # Returns why *error* happened, without the path when the system says it.
    # :nodoc:
    def self.reason(error : Exception) : String
      system = error.os_error.try(&.message.try(&.downcase)) if error.is_a?(IO::Error)
      system || error.message || error.class.name
    end
  end
end
