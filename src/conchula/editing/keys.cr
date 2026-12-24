require "calamus"

# What the modal widgets and commands share: Kakoune's keys as data, and drawing over styled text. :nodoc:
module Conchula::Editing
  # Builds the action a key runs from the count typed before it, 0 for none.
  alias Act = Proc(Int32, Calamus::Action)
  # Builds the action a key runs from the count and the character typed after it, nil when that character means
  # nothing to it.
  alias CharAct = Proc(Int32, Char, Calamus::Action?)

  # What a key can run into that its host reports instead of raising.
  alias Failure = Calamus::ActionError | Calamus::NoSelectionsError | Calamus::PatternError |
                  Calamus::ReadOnlyError | Calamus::RegisterError

  # A key that asks for more before it acts: a regex in a prompt, or the target of a jump.
  enum Ask
    Goto
    GotoExtend
    SearchForward
    SearchBackward
    ExtendForward
    ExtendBackward
    SelectMatches
    SplitMatches
    KeepMatching
    KeepNotMatching

    # Returns whether the key waits for a jump target rather than a regex.
    def jump? : Bool
      goto? || goto_extend?
    end

    # Returns what the prompt shows before the typed regex.
    def label : String
      case self
      in .goto?, .goto_extend? then ""
      in .search_forward?      then "/"
      in .search_backward?     then "search back: "
      in .extend_forward?      then "?"
      in .extend_backward?     then "extend back: "
      in .select_matches?      then "select: "
      in .split_matches?       then "split: "
      in .keep_matching?       then "keep: "
      in .keep_not_matching?   then "drop: "
      end
    end

    # Returns the action for the *regex* typed in the prompt, the last searched one when empty. Raises
    # `Calamus::PatternError` when it does not compile.
    def action(regex : String, count : Int32) : Calamus::Action
      pattern = regex.empty? ? nil : Calamus::Pattern.new(regex)
      n = Math.max(count, 1)
      case self
      in .goto?, .goto_extend? then raise ArgumentError.new("#{self} takes no regex")
      in .search_forward?      then Calamus::Actions::Search.new(pattern, count: n)
      in .search_backward?     then Calamus::Actions::Search.new(pattern, backward: true, count: n)
      in .extend_forward?      then Calamus::Actions::Search.new(pattern, extend: true, count: n)
      in .extend_backward?     then Calamus::Actions::Search.new(pattern, backward: true, extend: true, count: n)
      in .select_matches?      then Calamus::Actions::SelectMatches.new(pattern)
      in .split_matches?       then Calamus::Actions::SplitMatches.new(pattern)
      in .keep_matching?       then Calamus::Actions::KeepMatching.new(pattern)
      in .keep_not_matching?   then Calamus::Actions::KeepMatching.new(pattern, invert: true)
      end
    end
  end

  # A key: the names it matches, the label and text a help pane shows, and what it does; *C* is what the host adds
  # to the shared effects.
  record Entry(C), keys : Array(String), label : String, help : String, effect : Act | CharAct | Ask | C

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

  # Returns the keys that move the cursors.
  def self.moves(host : C.class) : Array(Entry(C)) forall C
    [
      Entry(C).new(%w(h left), "h ←", "left", move(:left)),
      Entry(C).new(%w(j down), "j ↓", "down", move(:down)),
      Entry(C).new(%w(k up), "k ↑", "up", move(:up)),
      Entry(C).new(%w(l right), "l →", "right", move(:right)),
      Entry(C).new(%w(H shift+left), "H J K L", "extend", move(:left, true)),
      Entry(C).new(%w(J shift+down), "", "", move(:down, true)),
      Entry(C).new(%w(K shift+up), "", "", move(:up, true)),
      Entry(C).new(%w(L shift+right), "", "", move(:right, true)),
      Entry(C).new(%w(w), "w e b", "word start, end, back", word(:next_start)),
      Entry(C).new(%w(e), "", "", word(:next_end)),
      Entry(C).new(%w(b), "", "", word(:previous_start)),
      Entry(C).new(%w(W), "W E B", "extend by word", word(:next_start, extending: true)),
      Entry(C).new(%w(E), "", "", word(:next_end, extending: true)),
      Entry(C).new(%w(B), "", "", word(:previous_start, extending: true)),
      Entry(C).new(%w(alt+w), "alt+w e b", "by WORD", word(:next_start, big: true)),
      Entry(C).new(%w(alt+e), "", "", word(:next_end, big: true)),
      Entry(C).new(%w(alt+b), "", "", word(:previous_start, big: true)),
      Entry(C).new(%w(alt+shift+w), "", "", word(:next_start, true, true)),
      Entry(C).new(%w(alt+shift+e), "", "", word(:next_end, true, true)),
      Entry(C).new(%w(alt+shift+b), "", "", word(:previous_start, true, true)),
      Entry(C).new(%w(f), "f t ‹c›", "to char, onto / before", to_char(true)),
      Entry(C).new(%w(t), "", "", to_char(false)),
      Entry(C).new(%w(F), "F T ‹c›", "extend to char", to_char(true, extending: true)),
      Entry(C).new(%w(T), "", "", to_char(false, extending: true)),
      Entry(C).new(%w(alt+f), "alt+f t", "back to char", to_char(true, true)),
      Entry(C).new(%w(alt+t), "", "", to_char(false, true)),
      Entry(C).new(%w(alt+shift+f), "", "", to_char(true, true, true)),
      Entry(C).new(%w(alt+shift+t), "", "", to_char(false, true, true)),
      Entry(C).new(%w(m), "m M", "matching bracket", plain(Calamus::Actions::SelectMatching.new)),
      Entry(C).new(%w(M), "", "", plain(Calamus::Actions::SelectMatching.new(extend: true))),
      Entry(C).new(%w(alt+m), "", "", plain(Calamus::Actions::SelectMatching.new(backward: true))),
      Entry(C).new(%w(alt+shift+m), "", "", plain(Calamus::Actions::SelectMatching.new(backward: true, extend: true))),
      Entry(C).new(%w(g), "g ‹hlijke›", "go to; with a count, line", Ask::Goto),
      Entry(C).new(%w(G), "G ‹…›", "extend to", Ask::GotoExtend),
      Entry(C).new(%w(ctrl+o), "ctrl+o tab", "jump back / forward", plain(Calamus::Actions::JumpBackward.new)),
      Entry(C).new(%w(tab), "", "", plain(Calamus::Actions::JumpForward.new)),
      Entry(C).new(%w(ctrl+s), "ctrl+s", "save jump", plain(Calamus::Actions::PushJump.new)),
    ]
  end

  # Returns the keys that change what is selected.
  def self.selects(host : C.class) : Array(Entry(C)) forall C
    [
      Entry(C).new(%w(x), "x alt+x", "whole lines / trim", plain(Calamus::Actions::SelectWholeLines.new)),
      Entry(C).new(%w(alt+x), "", "", plain(Calamus::Actions::TrimPartialLines.new)),
      Entry(C).new(%w(%), "%", "everything", plain(Calamus::Actions::SelectAll.new)),
      Entry(C).new(%w(;), "; alt+;", "collapse / flip", plain(Calamus::Actions::Collapse.new)),
      Entry(C).new(%w(alt+;), "", "", plain(Calamus::Actions::Flip.new)),
      Entry(C).new(%w(,), ", alt+,", "keep / drop main", plain(Calamus::Actions::KeepSelection.new)),
      Entry(C).new(%w(alt+,), "", "", plain(Calamus::Actions::RemoveSelection.new)),
      Entry(C).new(["("], "( )", "rotate main", plain(Calamus::Actions::RotateSelections.new(backward: true))),
      Entry(C).new([")"], "", "", plain(Calamus::Actions::RotateSelections.new)),
      Entry(C).new(%w(_), "_", "trim blanks", plain(Calamus::Actions::Trim.new)),
      Entry(C).new(%w(alt+s), "alt+s", "split lines", ->(n : Int32) { Calamus::Actions::SplitLines.new(Math.max(n, 1)).as(Calamus::Action) }),
      Entry(C).new(%w(C), "C alt+C", "copy to next / previous line", ->(n : Int32) { Calamus::Actions::CopyToNextLines.new(Math.max(n, 1)).as(Calamus::Action) }),
      Entry(C).new(%w(alt+shift+c), "", "", ->(n : Int32) { Calamus::Actions::CopyToNextLines.new(Math.max(n, 1), backward: true).as(Calamus::Action) }),
      Entry(C).new(%w(alt+i), "alt+i alt+a", "inside / around object", object(true)),
      Entry(C).new(%w(alt+a), "", "", object(false)),
      Entry(C).new(%w([), "[ ] ‹obj›", "to object start / end", object(false, :begin)),
      Entry(C).new(%w(]), "", "", object(false, :end)),
      Entry(C).new(%w({), "{ } ‹obj›", "extend to start / end", object(false, :begin, true)),
      Entry(C).new(%w(}), "", "", object(false, :end, true)),
      Entry(C).new(%w(Z), "Z z", "save / restore", plain(Calamus::Actions::SaveSelections.new)),
      Entry(C).new(%w(z), "", "", plain(Calamus::Actions::RestoreSelections.new)),
      Entry(C).new(%w(alt+u), "alt+u alt+U", "undo / redo selection", plain(Calamus::Actions::UndoSelections.new)),
      Entry(C).new(%w(alt+shift+u), "", "", plain(Calamus::Actions::UndoSelections.new(redo: true))),
    ]
  end

  # Returns the keys that search.
  def self.searches(host : C.class) : Array(Entry(C)) forall C
    [
      Entry(C).new(%w(/), "/ alt+/", "search forward / back", Ask::SearchForward),
      Entry(C).new(%w(alt+/), "", "", Ask::SearchBackward),
      Entry(C).new(%w(?), "? alt+?", "extend by search", Ask::ExtendForward),
      Entry(C).new(%w(alt+?), "", "", Ask::ExtendBackward),
      Entry(C).new(%w(n), "n alt+n", "next / previous match", ->(n : Int32) { Calamus::Actions::SearchNext.new(count: Math.max(n, 1)).as(Calamus::Action) }),
      Entry(C).new(%w(alt+n), "", "", ->(n : Int32) { Calamus::Actions::SearchNext.new(backward: true, count: Math.max(n, 1)).as(Calamus::Action) }),
      Entry(C).new(%w(N), "N alt+N", "add next / previous", ->(n : Int32) { Calamus::Actions::SearchNext.new(append: true, count: Math.max(n, 1)).as(Calamus::Action) }),
      Entry(C).new(%w(alt+shift+n), "", "", ->(n : Int32) { Calamus::Actions::SearchNext.new(append: true, backward: true, count: Math.max(n, 1)).as(Calamus::Action) }),
      Entry(C).new(%w(*), "* alt+*", "search the selection", plain(Calamus::Actions::UseSelectionAsPattern.new)),
      Entry(C).new(%w(alt+*), "", "", plain(Calamus::Actions::UseSelectionAsPattern.new(word_boundaries: false))),
      Entry(C).new(%w(s), "s S", "select / split by regex", Ask::SelectMatches),
      Entry(C).new(%w(S), "", "", Ask::SplitMatches),
      Entry(C).new(%w(alt+k), "alt+k alt+K", "keep matching / not", Ask::KeepMatching),
      Entry(C).new(%w(alt+shift+k), "", "", Ask::KeepNotMatching),
    ]
  end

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
end
