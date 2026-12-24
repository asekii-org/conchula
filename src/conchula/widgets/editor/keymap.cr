module Conchula::Widgets
  class Editor
    # What the widget itself does on a key.
    enum Command
      PageDown
      PageUp
      HalfDown
      HalfUp
      LineDown
      LineUp
      # Waits for the key of a view motion.
      View
      Wrap
      # Waits for the register that the next key uses.
      Register
      # Copies the selections to the system clipboard.
      Copy
      # Inserts the system clipboard's text.
      PasteClipboard
      # Selects the next completion candidate, or indents when there is none.
      CompleteNext
      CompletePrevious
    end

    # An action that works on a register: *default*, unless one was picked with
    # `Command::Register`. *build* gets the typed count, 0 without one.
    record Registered, default : Char, build : Proc(Int32, Char, Calamus::Action)

    # Splits the line at every cursor and repeats its indentation. :nodoc:
    record NewLine < Calamus::Action do
      def insert_mode? : Bool
        true
      end

      def call(view : Calamus::View) : Nil
        buffer = view.buffer
        indents = [] of String
        view.selections.each do |selection|
          cursor = selection.cursor
          head = buffer[cursor.line].to_s.byte_slice(0, cursor.column.to_i)
          indents << (head[/\A[ \t]*/]? || "")
        end
        Calamus::Actions::Type.new("\n").call(view)
        view.selections.insert(indents) if indents.any? { |indent| !indent.empty? }
      end
    end

    # The keys of an `Editor`, by mode. Keys are named as `TUI::Key#to_s` names
    # them: `"w"`, `"alt+shift+w"`, `"ctrl+n"`, `"enter"`.
    #
    # ```
    # keymap = Conchula::Widgets::Editor::Keymap.modal
    # keymap.bind("ctrl+l", Conchula::Widgets::Editor::Command::Wrap)
    # editor = Conchula::Widgets::Editor.new("text", keymap: keymap)
    # ```
    class Keymap
      # What a key can run: an `Editor::Command`, a calamus action built from
      # the typed count or from the character typed next, or a prompt.
      alias Effect = Editing::Act | Editing::CharAct | Editing::Ask | Command | Registered

      # Keys with the text that describes them. Entries without a label belong
      # to the one before.
      alias Entry = Editing::Entry(Command | Registered)

      # A titled group of keys.
      record Section, title : String, entries : Array(Entry), insert : Bool = false

      @normal = {} of String => Effect
      @insert = {} of String => Effect
      @sections : Array(Section)

      # Creates a keymap from *sections*. The first entry to name a key gets it.
      def initialize(@sections : Array(Section))
        @sections.each do |section|
          keys = table(section.insert)
          section.entries.each do |entry|
            entry.keys.each { |key| keys[key] ||= entry.effect.as(Effect) }
          end
        end
      end

      # Returns a new keymap with Kakoune's normal and insert mode keys.
      def self.modal : Keymap
        new([
          Section.new("Move", Editing.moves(Command | Registered) + line_ends),
          Section.new("Select", Editing.selects(Command | Registered)),
          Section.new("Search", Editing.searches(Command | Registered)),
          Section.new("Insert", inserts),
          Section.new("Change", changes),
          Section.new("View", views),
          Section.new("Insert mode", typing, insert: true),
        ])
      end

      # Makes *key* run *effect* in normal mode, or in insert mode when *insert*
      # is set.
      def bind(key : String, effect : Effect, *, insert : Bool = false) : self
        table(insert)[key] = effect
        self
      end

      # Removes *key* from normal mode, or from insert mode when *insert* is set.
      def unbind(key : String, *, insert : Bool = false) : self
        table(insert).delete(key)
        self
      end

      # Returns what *key* runs in normal mode, or in insert mode when *insert*
      # is set.
      def []?(key : String, *, insert : Bool = false) : Effect?
        table(insert)[key]?
      end

      # Returns the groups of keys the keymap was created from, for a help view.
      # Changes by `#bind` and `#unbind` do not show in it.
      def sections : Array(Section)
        @sections
      end

      private def table(insert : Bool) : Hash(String, Effect)
        insert ? @insert : @normal
      end

      private def self.act(&block : Int32 -> Calamus::Action) : Editing::Act
        block
      end

      private def self.times(&block : Int32 -> Calamus::Action) : Editing::Act
        ->(count : Int32) { block.call(Math.max(count, 1)) }
      end

      private def self.char(&block : Int32, Char -> Calamus::Action?) : Editing::CharAct
        block
      end

      private def self.register(default : Char, &block : Int32, Char -> Calamus::Action) : Registered
        Registered.new(default, block)
      end

      private def self.enter(mode : Calamus::InsertMode) : Editing::Act
        times { |n| Calamus::Actions::EnterInsert.new(mode, n).as(Calamus::Action) }
      end

      private def self.cursor(motion : Calamus::Actions::InsertMotion) : Editing::Act
        Editing.plain(Calamus::Actions::MoveInsertCursor.new(motion))
      end

      private def self.line_ends : Array(Entry)
        [
          Entry.new(%w(home), "home end", "line start / end", Editing.plain(Calamus::Actions::SelectToLineBegin.new)),
          Entry.new(%w(end), "", "", Editing.plain(Calamus::Actions::SelectToLineEnd.new)),
          Entry.new(%w(shift+home), "", "", Editing.plain(Calamus::Actions::SelectToLineBegin.new(extend: true))),
          Entry.new(%w(shift+end), "", "", Editing.plain(Calamus::Actions::SelectToLineEnd.new(extend: true))),
        ]
      end

      private def self.inserts : Array(Entry)
        [
          Entry.new(%w(i), "i a", "insert before / after", enter(:insert)),
          Entry.new(%w(a), "", "", enter(:append)),
          Entry.new(%w(I), "I A", "insert at line start / end", enter(:insert_at_line_begin)),
          Entry.new(%w(A), "", "", enter(:append_at_line_end)),
          Entry.new(%w(o), "o O", "open a line below / above", enter(:open_line_below)),
          Entry.new(%w(O), "", "", enter(:open_line_above)),
          Entry.new(%w(c), "c alt+c", "change / without yanking",
            register('"') { |_, name| Calamus::Actions::Change.new(name).as(Calamus::Action) }),
          Entry.new(%w(alt+c), "", "",
            register('"') { |_, name| Calamus::Actions::Change.new(name, yank: false).as(Calamus::Action) }),
          Entry.new(%w(.), ".", "repeat the last insertion", Editing.plain(Calamus::Actions::RepeatLastInsert.new)),
        ]
      end

      private def self.changes : Array(Entry)
        [
          Entry.new(%w(d), "d alt+d", "delete / without yanking",
            register('"') { |_, name| Calamus::Actions::Delete.new(name).as(Calamus::Action) }),
          Entry.new(%w(alt+d), "", "",
            register('"') { |_, name| Calamus::Actions::Delete.new(name, yank: false).as(Calamus::Action) }),
          Entry.new(%w(y), "y Y", "yank / copy to clipboard",
            register('"') { |_, name| Calamus::Actions::Yank.new(name).as(Calamus::Action) }),
          Entry.new(%w(Y), "", "", Command::Copy),
          Entry.new(%w(p), "p P", "paste after / before", paste(:append)),
          Entry.new(%w(P), "", "", paste(:insert)),
          Entry.new(%w(R), "R", "replace with yanked text", paste(:replace)),
          Entry.new(%w(ctrl+v), "ctrl+v", "paste the clipboard", Command::PasteClipboard),
          Entry.new(%w("), "\" ‹reg›", "use a register", Command::Register),
          Entry.new(%w(r), "r ‹char›", "replace each character",
            char { |_, c| Calamus::Actions::ReplaceChars.new(c).as(Calamus::Action?) }),
          Entry.new(%w(u), "u U", "undo / redo", times { |n| Calamus::Actions::Undo.new(n).as(Calamus::Action) }),
          Entry.new(%w(U), "", "", times { |n| Calamus::Actions::Undo.new(n, redo: true).as(Calamus::Action) }),
          Entry.new(%w(>), "> <", "indent / deindent", times { |n| Calamus::Actions::Indent.new(n).as(Calamus::Action) }),
          Entry.new(%w(<), "", "", times { |n| Calamus::Actions::Deindent.new(n).as(Calamus::Action) }),
          Entry.new(%w(alt+j), "alt+j", "join lines", Editing.plain(Calamus::Actions::JoinLines.new)),
          Entry.new(%w(alt+shift+j), "", "", Editing.plain(Calamus::Actions::JoinLines.new(select_spaces: true))),
          Entry.new(%w(alt+o), "alt+o alt+O", "empty line below / above",
            times { |n| Calamus::Actions::AddEmptyLines.new(n).as(Calamus::Action) }),
          Entry.new(%w(alt+shift+o), "", "",
            times { |n| Calamus::Actions::AddEmptyLines.new(n, above: true).as(Calamus::Action) }),
          Entry.new(%w(#), "#", "toggle comment", Editing.plain(Calamus::Actions::ToggleComment.new)),
          Entry.new(%w(`), "` ~ alt+`", "lower, upper, swap case", recase(:lower)),
          Entry.new(%w(~), "", "", recase(:upper)),
          Entry.new(%w(alt+`), "", "", recase(:swap)),
          Entry.new(%w(&), "& alt+&", "align / copy indent", Editing.plain(Calamus::Actions::Align.new)),
          Entry.new(%w(alt+&), "", "",
            act { |n| Calamus::Actions::CopyIndent.new(n > 0 ? n - 1 : nil).as(Calamus::Action) }),
          Entry.new(%w(@), "@ alt+@", "tabs to spaces / back",
            act { |n| Calamus::Actions::TabsToSpaces.new(n > 0 ? n : nil).as(Calamus::Action) }),
          Entry.new(%w(alt+@), "", "",
            act { |n| Calamus::Actions::SpacesToTabs.new(n > 0 ? n : nil).as(Calamus::Action) }),
          Entry.new(%w{alt+)}, "alt+) alt+(", "rotate the texts",
            act { |n| Calamus::Actions::RotateContents.new(n).as(Calamus::Action) }),
          Entry.new(%w{alt+(}, "", "",
            act { |n| Calamus::Actions::RotateContents.new(n, backward: true).as(Calamus::Action) }),
          Entry.new(%w(q), "q Q", "replay / record a macro",
            register('@') { |n, name| Calamus::Actions::ReplayMacro.new(name, Math.max(n, 1)).as(Calamus::Action) }),
          Entry.new(%w(Q), "", "",
            register('@') { |_, name| Calamus::Actions::ToggleMacroRecording.new(name).as(Calamus::Action) }),
        ]
      end

      private def self.views : Array(Entry)
        [
          Entry.new(%w(pgdown ctrl+f), "pgdn ctrl+f", "page down", Command::PageDown),
          Entry.new(%w(pgup ctrl+b), "pgup ctrl+b", "page up", Command::PageUp),
          Entry.new(%w(ctrl+d), "ctrl+d ctrl+u", "half page", Command::HalfDown),
          Entry.new(%w(ctrl+u), "", "", Command::HalfUp),
          Entry.new(%w(ctrl+e), "ctrl+e ctrl+y", "one line", Command::LineDown),
          Entry.new(%w(ctrl+y), "", "", Command::LineUp),
          Entry.new(%w(v), "v ‹ctbjkhl›", "center, top, bottom, scroll", Command::View),
          Entry.new(%w(ctrl+w), "ctrl+w", "wrap", Command::Wrap),
        ]
      end

      private def self.typing : Array(Entry)
        [
          Entry.new(%w(esc), "esc", "normal mode", Editing.plain(Calamus::Actions::ExitInsert.new)),
          Entry.new(%w(enter shift+enter), "enter", "new line, same indent", Editing.plain(NewLine.new)),
          Entry.new(%w(backspace ctrl+h ctrl+backspace), "backspace", "delete before", Editing.plain(Calamus::Actions::EraseBefore.new)),
          Entry.new(%w(delete), "delete", "delete after", Editing.plain(Calamus::Actions::EraseAfter.new)),
          Entry.new(%w(left), "← → ↑ ↓", "move the cursors", cursor(:left)),
          Entry.new(%w(right), "", "", cursor(:right)),
          Entry.new(%w(up), "", "", cursor(:up)),
          Entry.new(%w(down), "", "", cursor(:down)),
          Entry.new(%w(home), "home end", "line start / end", cursor(:line_begin)),
          Entry.new(%w(end), "", "", cursor(:line_end)),
          Entry.new(%w(tab), "tab shift+tab", "next / previous candidate", Command::CompleteNext),
          Entry.new(%w(shift+tab), "", "", Command::CompletePrevious),
          Entry.new(%w(ctrl+n), "ctrl+n ctrl+p", "select a candidate", Editing.plain(Calamus::Actions::SelectCandidate.new(1))),
          Entry.new(%w(ctrl+p), "", "", Editing.plain(Calamus::Actions::SelectCandidate.new(-1))),
          Entry.new(%w(ctrl+x), "ctrl+x ‹wlf›", "complete word, line, file", char { |_, c| completer(c) }),
          Entry.new(%w(ctrl+r), "ctrl+r ‹reg›", "insert a register",
            char { |_, c| Calamus::Actions::InsertRegister.new(c).as(Calamus::Action?) }),
          Entry.new(%w(ctrl+v), "ctrl+v", "paste the clipboard", Command::PasteClipboard),
          Entry.new(%w(ctrl+u), "ctrl+u", "start a new undo step", Editing.plain(Calamus::Actions::CommitUndoGroup.new)),
        ]
      end

      private def self.paste(mode : Calamus::PasteMode) : Registered
        register('"') { |_, name| Calamus::Actions::Paste.new(mode, name).as(Calamus::Action) }
      end

      private def self.recase(to : Calamus::Actions::Case) : Editing::Act
        Editing.plain(Calamus::Actions::ChangeCase.new(to))
      end

      private def self.completer(key : Char) : Calamus::Action?
        case key
        when 'w' then Calamus::Actions::ExplicitComplete.new(Calamus::Completers::Words.new)
        when 'l' then Calamus::Actions::ExplicitComplete.new(Calamus::Completers::Lines.new)
        when 'f' then Calamus::Actions::ExplicitComplete.new(Calamus::Completers::Filenames.new)
        end
      end
    end
  end
end
