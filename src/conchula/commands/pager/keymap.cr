require "calamus"

module Conchula::Commands::Pager
  # What the pager does on a key besides running a calamus action.
  enum Command
    Quit
    Abort
    Help
    Wrap
    Raw
    CodeMode
    Yank
    PageDown
    PageUp
    HalfDown
    HalfUp
    LineDown
    LineUp
    # Waits for the key of a `VIEW` motion.
    View
    # Opens the prompt for a pager command such as `wrap` or `code box`.
    Prompt
    SearchForward
    SearchBackward
    ExtendForward
    ExtendBackward
    SelectMatches
    SplitMatches
    KeepMatching
    KeepNotMatching
    Goto
    GotoExtend
  end

  # Builds the action a key runs from the count typed before it, 0 for none.
  alias Act = Proc(Int32, Calamus::Action)
  # Builds the action a key runs from the count and the character typed after it, nil when that character means
  # nothing to it.
  alias CharAct = Proc(Int32, Char, Calamus::Action?)

  # A key of the pager: the names it matches, the label and text the help pane shows, and what it does.
  record Entry, keys : Array(String), label : String, help : String, effect : Act | CharAct | Command

  # Where the view moves on the key after `v`.
  enum ViewMotion
    Center
    Top
    Bottom
    Down
    Up
    Left
    Right
  end

  VIEW = {'v' => ViewMotion::Center, 'c' => ViewMotion::Center, 't' => ViewMotion::Top, 'b' => ViewMotion::Bottom,
          'j' => ViewMotion::Down, 'k' => ViewMotion::Up, 'h' => ViewMotion::Left, 'l' => ViewMotion::Right}

  GOTO = {'g' => Calamus::Actions::GotoTarget::BufferBegin, 'k' => Calamus::Actions::GotoTarget::BufferBegin,
          'j' => Calamus::Actions::GotoTarget::LastLine, 'e' => Calamus::Actions::GotoTarget::BufferEnd,
          'h' => Calamus::Actions::GotoTarget::LineBegin, 'l' => Calamus::Actions::GotoTarget::LineEnd,
          'i' => Calamus::Actions::GotoTarget::FirstNonBlank}

  # The text objects after `alt+i`, `alt+a`, `[`, `]`, `{` and `}`.
  OBJECTS = {'w' => Calamus::Actions::TextObject::Word, 'W' => Calamus::Actions::TextObject::BigWord,
             's' => Calamus::Actions::TextObject::Sentence, 'p' => Calamus::Actions::TextObject::Paragraph,
             ' ' => Calamus::Actions::TextObject::Whitespace, 'i' => Calamus::Actions::TextObject::Indent,
             'n' => Calamus::Actions::TextObject::Number, 'u' => Calamus::Actions::TextObject::Argument}

  # The delimiters after `alt+i`, `alt+a`, `[`, `]`, `{` and `}`, by the characters that name them.
  SURROUNDINGS = {'b' => {'(', ')'}, '(' => {'(', ')'}, ')' => {'(', ')'}, 'B' => {'{', '}'}, '{' => {'{', '}'},
                  '}' => {'{', '}'}, 'r' => {'[', ']'}, '[' => {'[', ']'}, ']' => {'[', ']'}, 'a' => {'<', '>'},
                  '<' => {'<', '>'}, '>' => {'<', '>'}, 'Q' => {'"', '"'}, '"' => {'"', '"'}, 'q' => {'\'', '\''},
                  '\'' => {'\'', '\''}, 'g' => {'`', '`'}, '`' => {'`', '`'}}

  # Returns the action that moves the cursors in *direction*, extending the selections when *extending*.
  def self.move(direction : Calamus::Actions::Direction, extending : Bool = false) : Act
    ->(n : Int32) { Calamus::Actions::MoveCursor.new(direction, Math.max(n, 1), extending).as(Calamus::Action) }
  end

  # :ditto:
  def self.word(target : Calamus::Actions::WordTarget, big : Bool = false, extending : Bool = false) : Act
    type = big ? Calamus::WordType::BigWord : Calamus::WordType::Word
    ->(n : Int32) { Calamus::Actions::SelectWord.new(target, type, Math.max(n, 1), extending).as(Calamus::Action) }
  end

  # Returns the action that selects to the character typed next.
  def self.to_char(inclusive : Bool, backward : Bool = false, extending : Bool = false) : CharAct
    ->(n : Int32, c : Char) do
      Calamus::Actions::SelectToChar.new(c, Math.max(n, 1), inclusive, backward, extending).as(Calamus::Action?)
    end
  end

  # Returns the action that selects the object the character typed next names: inside it when *inner*, from the
  # cursor to one *side* of it otherwise.
  def self.object(inner : Bool, side : Calamus::ObjectSide = Calamus::ObjectSide::Both, extending : Bool = false) : CharAct
    ->(n : Int32, c : Char) do
      count = Math.max(n, 1)
      if object = OBJECTS[c]?
        Calamus::Actions::SelectObject.new(object, inner, side, extending, count: count).as(Calamus::Action?)
      elsif pair = SURROUNDINGS[c]?
        Calamus::Actions::SelectSurrounding.new(pair[0], pair[1], inner, side, extending, count: count).as(Calamus::Action?)
      end
    end
  end

  # Returns the action that runs *action* with no count.
  def self.plain(action : Calamus::Action) : Act
    ->(_n : Int32) { action.as(Calamus::Action) }
  end

  # The pager's keys by help pane section, Kakoune's normal mode on a buffer that cannot change.
  SECTIONS = [
    {"Move", [
      Entry.new(%w(h left), "h ←", "left", move(:left)),
      Entry.new(%w(j down), "j ↓", "down", move(:down)),
      Entry.new(%w(k up), "k ↑", "up", move(:up)),
      Entry.new(%w(l right), "l →", "right", move(:right)),
      Entry.new(%w(H shift+left), "H J K L", "extend", move(:left, true)),
      Entry.new(%w(J shift+down), "", "", move(:down, true)),
      Entry.new(%w(K shift+up), "", "", move(:up, true)),
      Entry.new(%w(L shift+right), "", "", move(:right, true)),
      Entry.new(%w(w), "w e b", "word start, end, back", word(:next_start)),
      Entry.new(%w(e), "", "", word(:next_end)),
      Entry.new(%w(b), "", "", word(:previous_start)),
      Entry.new(%w(W), "W E B", "extend by word", word(:next_start, extending: true)),
      Entry.new(%w(E), "", "", word(:next_end, extending: true)),
      Entry.new(%w(B), "", "", word(:previous_start, extending: true)),
      Entry.new(%w(alt+w), "alt+w e b", "by WORD", word(:next_start, big: true)),
      Entry.new(%w(alt+e), "", "", word(:next_end, big: true)),
      Entry.new(%w(alt+b), "", "", word(:previous_start, big: true)),
      Entry.new(%w(alt+shift+w), "", "", word(:next_start, true, true)),
      Entry.new(%w(alt+shift+e), "", "", word(:next_end, true, true)),
      Entry.new(%w(alt+shift+b), "", "", word(:previous_start, true, true)),
      Entry.new(%w(f), "f t ‹c›", "to char, onto / before", to_char(true)),
      Entry.new(%w(t), "", "", to_char(false)),
      Entry.new(%w(F), "F T ‹c›", "extend to char", to_char(true, extending: true)),
      Entry.new(%w(T), "", "", to_char(false, extending: true)),
      Entry.new(%w(alt+f), "alt+f t", "back to char", to_char(true, true)),
      Entry.new(%w(alt+t), "", "", to_char(false, true)),
      Entry.new(%w(alt+shift+f), "", "", to_char(true, true, true)),
      Entry.new(%w(alt+shift+t), "", "", to_char(false, true, true)),
      Entry.new(%w(m), "m M", "matching bracket", plain(Calamus::Actions::SelectMatching.new)),
      Entry.new(%w(M), "", "", plain(Calamus::Actions::SelectMatching.new(extend: true))),
      Entry.new(%w(alt+m), "", "", plain(Calamus::Actions::SelectMatching.new(backward: true))),
      Entry.new(%w(alt+shift+m), "", "", plain(Calamus::Actions::SelectMatching.new(backward: true, extend: true))),
      Entry.new(%w(g), "g ‹hlijke›", "go to; with a count, line", Command::Goto),
      Entry.new(%w(G), "G ‹…›", "extend to", Command::GotoExtend),
      Entry.new(%w(ctrl+o), "ctrl+o tab", "jump back / forward", plain(Calamus::Actions::JumpBackward.new)),
      Entry.new(%w(tab), "", "", plain(Calamus::Actions::JumpForward.new)),
      Entry.new(%w(ctrl+s), "ctrl+s", "save jump", plain(Calamus::Actions::PushJump.new)),
    ]},
    {"Select", [
      Entry.new(%w(x), "x alt+x", "whole lines / trim", plain(Calamus::Actions::SelectWholeLines.new)),
      Entry.new(%w(alt+x), "", "", plain(Calamus::Actions::TrimPartialLines.new)),
      Entry.new(%w(%), "%", "everything", plain(Calamus::Actions::SelectAll.new)),
      Entry.new(%w(;), "; alt+;", "collapse / flip", plain(Calamus::Actions::Collapse.new)),
      Entry.new(%w(alt+;), "", "", plain(Calamus::Actions::Flip.new)),
      Entry.new(%w(,), ", alt+,", "keep / drop main", plain(Calamus::Actions::KeepSelection.new)),
      Entry.new(%w(alt+,), "", "", plain(Calamus::Actions::RemoveSelection.new)),
      Entry.new(["("], "( )", "rotate main", plain(Calamus::Actions::RotateSelections.new(backward: true))),
      Entry.new([")"], "", "", plain(Calamus::Actions::RotateSelections.new)),
      Entry.new(%w(_), "_", "trim blanks", plain(Calamus::Actions::Trim.new)),
      Entry.new(%w(alt+s), "alt+s", "split lines", ->(n : Int32) { Calamus::Actions::SplitLines.new(Math.max(n, 1)).as(Calamus::Action) }),
      Entry.new(%w(C), "C alt+C", "copy to next / previous line", ->(n : Int32) { Calamus::Actions::CopyToNextLines.new(Math.max(n, 1)).as(Calamus::Action) }),
      Entry.new(%w(alt+shift+c), "", "", ->(n : Int32) { Calamus::Actions::CopyToNextLines.new(Math.max(n, 1), backward: true).as(Calamus::Action) }),
      Entry.new(%w(alt+i), "alt+i alt+a", "inside / around object", object(true)),
      Entry.new(%w(alt+a), "", "", object(false)),
      Entry.new(%w([), "[ ] ‹obj›", "to object start / end", object(false, :begin)),
      Entry.new(%w(]), "", "", object(false, :end)),
      Entry.new(%w({), "{ } ‹obj›", "extend to start / end", object(false, :begin, true)),
      Entry.new(%w(}), "", "", object(false, :end, true)),
      Entry.new(%w(Z), "Z z", "save / restore", plain(Calamus::Actions::SaveSelections.new)),
      Entry.new(%w(z), "", "", plain(Calamus::Actions::RestoreSelections.new)),
      Entry.new(%w(alt+u), "alt+u alt+U", "undo / redo selection", plain(Calamus::Actions::UndoSelections.new)),
      Entry.new(%w(alt+shift+u), "", "", plain(Calamus::Actions::UndoSelections.new(redo: true))),
      Entry.new(%w(y), "y", "copy to the clipboard", Command::Yank),
    ]},
    {"Search", [
      Entry.new(%w(/), "/ alt+/", "search forward / back", Command::SearchForward),
      Entry.new(%w(alt+/), "", "", Command::SearchBackward),
      Entry.new(%w(?), "? alt+?", "extend by search", Command::ExtendForward),
      Entry.new(%w(alt+?), "", "", Command::ExtendBackward),
      Entry.new(%w(n), "n alt+n", "next / previous match", ->(n : Int32) { Calamus::Actions::SearchNext.new(count: Math.max(n, 1)).as(Calamus::Action) }),
      Entry.new(%w(alt+n), "", "", ->(n : Int32) { Calamus::Actions::SearchNext.new(backward: true, count: Math.max(n, 1)).as(Calamus::Action) }),
      Entry.new(%w(N), "N alt+N", "add next / previous", ->(n : Int32) { Calamus::Actions::SearchNext.new(append: true, count: Math.max(n, 1)).as(Calamus::Action) }),
      Entry.new(%w(alt+shift+n), "", "", ->(n : Int32) { Calamus::Actions::SearchNext.new(append: true, backward: true, count: Math.max(n, 1)).as(Calamus::Action) }),
      Entry.new(%w(*), "* alt+*", "search the selection", plain(Calamus::Actions::UseSelectionAsPattern.new)),
      Entry.new(%w(alt+*), "", "", plain(Calamus::Actions::UseSelectionAsPattern.new(word_boundaries: false))),
      Entry.new(%w(s), "s S", "select / split by regex", Command::SelectMatches),
      Entry.new(%w(S), "", "", Command::SplitMatches),
      Entry.new(%w(alt+k), "alt+k alt+K", "keep matching / not", Command::KeepMatching),
      Entry.new(%w(alt+shift+k), "", "", Command::KeepNotMatching),
    ]},
    {"View", [
      Entry.new(%w(pgdown ctrl+f), "pgdn ctrl+f", "page down", Command::PageDown),
      Entry.new(%w(pgup ctrl+b), "pgup ctrl+b", "page up", Command::PageUp),
      Entry.new(%w(ctrl+d), "ctrl+d ctrl+u", "half page", Command::HalfDown),
      Entry.new(%w(ctrl+u), "", "", Command::HalfUp),
      Entry.new(%w(ctrl+e), "ctrl+e ctrl+y", "one line", Command::LineDown),
      Entry.new(%w(ctrl+y), "", "", Command::LineUp),
      Entry.new(%w(v), "v ‹ctbjkhl›", "center, top, bottom, scroll", Command::View),
      Entry.new(%w(ctrl+w), "ctrl+w", "wrap", Command::Wrap),
      Entry.new(%w(alt+r), "alt+r", "rendered / raw", Command::Raw),
      Entry.new(%w(alt+c), "alt+c", "code blocks", Command::CodeMode),
      Entry.new(%w(:), ":", "command: wrap, raw, code ‹mode›, help, q", Command::Prompt),
      Entry.new(%w(f1), "f1", "this help", Command::Help),
      Entry.new(%w(q esc), "q esc", "quit", Command::Quit),
      Entry.new(%w(ctrl+c), "ctrl+c", "abort", Command::Abort),
    ]},
  ]

  # Each key name with what it does.
  KEYS = SECTIONS.each_with_object({} of String => Act | CharAct | Command) do |(_, entries), keys|
    entries.each { |entry| entry.keys.each { |key| keys[key] ||= entry.effect } }
  end
end
