module Conchula::GoTemplate
  # The kinds of lexical items of a template.
  enum ItemType
    Error
    Bool
    Char
    CharConstant
    Comment
    Complex
    Assign
    Declare
    EOF
    Field
    Identifier
    LeftDelim
    LeftParen
    Number
    Pipe
    RawString
    RightDelim
    RightParen
    Space
    String
    Text
    Variable
    Keyword
    Block
    Break
    Continue
    Dot
    Define
    Else
    End
    If
    Nil
    Range
    Template
    With
  end

  # A token with its byte position and line.
  record Item, type : ItemType, pos : Int32, val : String, line : Int32 do
    def to_s(io : IO) : Nil
      if type.eof?
        io << "EOF"
      elsif type.error?
        io << val
      elsif type > ItemType::Keyword
        io << '<' << val << '>'
      elsif val.size > 10
        io << GoFmt.quote(val[0, 10]) << "..."
      else
        io << GoFmt.quote(val)
      end
    end
  end

  KEYWORDS = {
    "."        => ItemType::Dot,
    "block"    => ItemType::Block,
    "break"    => ItemType::Break,
    "continue" => ItemType::Continue,
    "define"   => ItemType::Define,
    "else"     => ItemType::Else,
    "end"      => ItemType::End,
    "if"       => ItemType::If,
    "range"    => ItemType::Range,
    "nil"      => ItemType::Nil,
    "template" => ItemType::Template,
    "with"     => ItemType::With,
  }

  LEFT_DELIM    = "{{"
  RIGHT_DELIM   = "}}"
  LEFT_COMMENT  = "/*"
  RIGHT_COMMENT = "*/"
  EOF_RUNE      = -1

  # Splits template text into items, a port of Go's `text/template/parse` lexer.
  class Lexer
    private enum State
      Text
      LeftDelim
      Comment
      RightDelim
      InsideAction
      Space
      Identifier
      Field
      Variable
      Char
      Number
      Quote
      RawQuote
    end

    property? break_ok = true
    property? continue_ok = true
    @pos = 0
    @start = 0
    @at_eof = false
    @paren_depth = 0
    @line = 1
    @start_line = 1
    @inside_action = false
    @item : Item

    def initialize(@input : String)
      @item = Item.new(ItemType::EOF, 0, "EOF", 1)
    end

    # Returns the next item.
    def next_item : Item
      @item = Item.new(ItemType::EOF, @pos, "EOF", @start_line)
      state = @inside_action ? State::InsideAction : State::Text
      while state = step(state)
      end
      @item
    end

    private def step(state : State) : State?
      case state
      in .text?          then lex_text
      in .left_delim?    then lex_left_delim
      in .comment?       then lex_comment
      in .right_delim?   then lex_right_delim
      in .inside_action? then lex_inside_action
      in .space?         then lex_space
      in .identifier?    then lex_identifier
      in .field?         then lex_field_or_variable(ItemType::Field)
      in .variable?      then lex_variable
      in .char?          then lex_char
      in .number?        then lex_number
      in .quote?         then lex_quote
      in .raw_quote?     then lex_raw_quote
      end
    end

    private def next_rune : Int32
      if @pos >= @input.bytesize
        @at_eof = true
        return EOF_RUNE
      end
      reader = Char::Reader.new(@input, @pos)
      @pos += reader.current_char_width
      @line += 1 if reader.current_char == '\n'
      reader.current_char.ord
    end

    private def peek_rune : Int32
      r = next_rune
      backup
      r
    end

    private def backup : Nil
      return if @at_eof || @pos <= 0
      start = @pos - 1
      bytes = @input.to_slice
      while start > 0 && @pos - start < 4 && bytes[start] & 0xC0 == 0x80
        start -= 1
      end
      reader = Char::Reader.new(@input, start)
      start = @pos - 1 unless start + reader.current_char_width == @pos
      @line -= 1 if bytes[@pos - 1] == '\n'.ord
      @pos = start
    end

    private def slice(from : Int32, to : Int32 = @input.bytesize) : String
      @input.byte_slice(from, Math.max(to - from, 0))
    end

    private def this_item(type : ItemType) : Item
      item = Item.new(type, @start, slice(@start, @pos), @start_line)
      @start = @pos
      @start_line = @line
      item
    end

    private def emit(type : ItemType) : Nil
      @item = this_item(type)
      nil
    end

    private def emit_item(item : Item) : Nil
      @item = item
      nil
    end

    private def ignore : Nil
      @line += slice(@start, @pos).count('\n')
      @start = @pos
      @start_line = @line
    end

    private def accept(valid : String) : Bool
      r = next_rune
      return true if r >= 0 && valid.includes?(r.chr)
      backup
      false
    end

    private def accept_run(valid : String) : Nil
      while (r = next_rune) >= 0 && valid.includes?(r.chr)
      end
      backup
    end

    private def errorf(message : String) : Nil
      @item = Item.new(ItemType::Error, @start, message, @start_line)
      @start = 0
      @pos = 0
      @input = ""
      nil
    end

    private def lex_text : State?
      if x = slice(@pos).byte_index(LEFT_DELIM)
        if x > 0
          @pos += x
          trim = 0
          delim_end = @pos + LEFT_DELIM.bytesize
          if Lexer.left_trim_marker?(slice(delim_end))
            text = slice(@start, @pos)
            trim = text.bytesize - text.rstrip(" \t\r\n").bytesize
          end
          @pos -= trim
          @line += slice(@start, @pos).count('\n')
          item = this_item(ItemType::Text)
          @pos += trim
          ignore
          return emit_item(item) unless item.val.empty?
        end
        return State::LeftDelim
      end
      @pos = @input.bytesize
      if @pos > @start
        @line += slice(@start, @pos).count('\n')
        return emit(ItemType::Text)
      end
      emit(ItemType::EOF)
    end

    # Returns whether *s* starts with a trim marker followed by a space.
    def self.left_trim_marker?(s : String) : Bool
      s.bytesize >= 2 && s.byte_at(0) == '-'.ord && space?(s.byte_at(1).to_i)
    end

    # Returns whether *s* starts with a space followed by a trim marker.
    def self.right_trim_marker?(s : String) : Bool
      s.bytesize >= 2 && space?(s.byte_at(0).to_i) && s.byte_at(1) == '-'.ord
    end

    # Returns whether *r* is a space character of Go templates.
    def self.space?(r : Int32) : Bool
      r == ' '.ord || r == '\t'.ord || r == '\r'.ord || r == '\n'.ord
    end

    # Returns whether *r* may appear in an identifier.
    def self.alphanumeric?(r : Int32) : Bool
      return false if r < 0
      c = r.chr
      c == '_' || c.letter? || c.number?
    end

    private def at_right_delim : {Bool, Bool}
      rest = slice(@pos)
      return {true, true} if Lexer.right_trim_marker?(rest) && rest.byte_slice(2).starts_with?(RIGHT_DELIM)
      return {true, false} if rest.starts_with?(RIGHT_DELIM)
      {false, false}
    end

    private def lex_left_delim : State?
      @pos += LEFT_DELIM.bytesize
      trim = Lexer.left_trim_marker?(slice(@pos))
      after = trim ? 2 : 0
      if slice(@pos + after).starts_with?(LEFT_COMMENT)
        @pos += after
        ignore
        return State::Comment
      end
      item = this_item(ItemType::LeftDelim)
      @inside_action = true
      @pos += after
      ignore
      @paren_depth = 0
      emit_item(item)
    end

    private def lex_comment : State?
      @pos += LEFT_COMMENT.bytesize
      x = slice(@pos).byte_index(RIGHT_COMMENT)
      return errorf("unclosed comment") unless x
      @pos += x + RIGHT_COMMENT.bytesize
      delim, trim = at_right_delim
      return errorf("comment ends before closing delimiter") unless delim
      @line += slice(@start, @pos).count('\n')
      this_item(ItemType::Comment)
      @pos += 2 if trim
      @pos += RIGHT_DELIM.bytesize
      @pos += left_trim_length(slice(@pos)) if trim
      ignore
      State::Text
    end

    private def left_trim_length(s : String) : Int32
      s.bytesize - s.lstrip(" \t\r\n").bytesize
    end

    private def lex_right_delim : State?
      _, trim = at_right_delim
      if trim
        @pos += 2
        ignore
      end
      @pos += RIGHT_DELIM.bytesize
      item = this_item(ItemType::RightDelim)
      if trim
        @pos += left_trim_length(slice(@pos))
        ignore
      end
      @inside_action = false
      emit_item(item)
    end

    private def lex_inside_action : State?
      delim, _ = at_right_delim
      if delim
        return State::RightDelim if @paren_depth == 0
        return errorf("unclosed left paren")
      end
      r = next_rune
      case
      when r == EOF_RUNE
        errorf("unclosed action")
      when Lexer.space?(r)
        backup
        State::Space
      when r == '='.ord
        emit(ItemType::Assign)
      when r == ':'.ord
        return errorf("expected :=") unless next_rune == '='.ord
        emit(ItemType::Declare)
      when r == '|'.ord
        emit(ItemType::Pipe)
      when r == '"'.ord
        State::Quote
      when r == '`'.ord
        State::RawQuote
      when r == '$'.ord
        State::Variable
      when r == '\''.ord
        State::Char
      when r == '.'.ord && @pos < @input.bytesize && !@input.byte_at(@pos).chr.ascii_number?
        State::Field
      when r == '.'.ord || r == '+'.ord || r == '-'.ord || r.chr.ascii_number?
        backup
        State::Number
      when Lexer.alphanumeric?(r)
        backup
        State::Identifier
      when r == '('.ord
        @paren_depth += 1
        emit(ItemType::LeftParen)
      when r == ')'.ord
        @paren_depth -= 1
        return errorf("unexpected right paren") if @paren_depth < 0
        emit(ItemType::RightParen)
      when r <= 0x7F && GoUnicode.print?(r.chr)
        emit(ItemType::Char)
      else
        errorf("unrecognized character in action: #{Lexer.sharp_u(r)}")
      end
    end

    # Returns *r* in Go's `%#U` notation.
    def self.sharp_u(r : Int32) : String
      text = "U+" + r.to_s(16).upcase.rjust(4, '0')
      r >= 0 && GoUnicode.print?(r.chr) ? "#{text} '#{r.chr}'" : text
    end

    private def lex_space : State?
      spaces = 0
      loop do
        r = peek_rune
        break unless Lexer.space?(r)
        next_rune
        spaces += 1
      end
      rest = slice(@pos - 1)
      if Lexer.right_trim_marker?(rest) && rest.byte_slice(2).starts_with?(RIGHT_DELIM)
        backup
        return State::RightDelim if spaces == 1
      end
      emit(ItemType::Space)
    end

    private def lex_identifier : State?
      loop do
        r = next_rune
        next if Lexer.alphanumeric?(r)
        backup
        word = slice(@start, @pos)
        return errorf("bad character #{Lexer.sharp_u(r)}") unless at_terminator?
        if (key = KEYWORDS[word]?) && key > ItemType::Keyword
          return emit(ItemType::Identifier) if (key.break? && !break_ok?) || (key.continue? && !continue_ok?)
          return emit(key)
        end
        return emit(ItemType::Field) if word.starts_with?('.')
        return emit(ItemType::Bool) if word == "true" || word == "false"
        return emit(ItemType::Identifier)
      end
    end

    private def lex_variable : State?
      return emit(ItemType::Variable) if at_terminator?
      lex_field_or_variable(ItemType::Variable)
    end

    private def lex_field_or_variable(type : ItemType) : State?
      if at_terminator?
        return emit(type.variable? ? ItemType::Variable : ItemType::Dot)
      end
      r = 0
      loop do
        r = next_rune
        unless Lexer.alphanumeric?(r)
          backup
          break
        end
      end
      return errorf("bad character #{Lexer.sharp_u(r)}") unless at_terminator?
      emit(type)
    end

    private def at_terminator? : Bool
      r = peek_rune
      return true if Lexer.space?(r)
      return true if r == EOF_RUNE || r.in?('.'.ord, ','.ord, '|'.ord, ':'.ord, ')'.ord, '('.ord)
      slice(@pos).starts_with?(RIGHT_DELIM)
    end

    private def lex_char : State?
      loop do
        r = next_rune
        if r == '\\'.ord
          r = next_rune
          next if r != EOF_RUNE && r != '\n'.ord
          return errorf("unterminated character constant")
        end
        return errorf("unterminated character constant") if r == EOF_RUNE || r == '\n'.ord
        break if r == '\''.ord
      end
      emit(ItemType::CharConstant)
    end

    private def lex_number : State?
      return errorf("bad number syntax: #{GoFmt.quote(slice(@start, @pos))}") unless scan_number
      sign = peek_rune
      if sign == '+'.ord || sign == '-'.ord
        if !scan_number || @input.byte_at(@pos - 1) != 'i'.ord
          return errorf("bad number syntax: #{GoFmt.quote(slice(@start, @pos))}")
        end
        return emit(ItemType::Complex)
      end
      emit(ItemType::Number)
    end

    private def scan_number : Bool
      accept("+-")
      digits = "0123456789_"
      if accept("0")
        if accept("xX")
          digits = "0123456789abcdefABCDEF_"
        elsif accept("oO")
          digits = "01234567_"
        elsif accept("bB")
          digits = "01_"
        end
      end
      accept_run(digits)
      accept_run(digits) if accept(".")
      if digits.size == 11 && accept("eE")
        accept("+-")
        accept_run("0123456789_")
      end
      if digits.size == 23 && accept("pP")
        accept("+-")
        accept_run("0123456789_")
      end
      accept("i")
      if Lexer.alphanumeric?(peek_rune)
        next_rune
        return false
      end
      true
    end

    private def lex_quote : State?
      loop do
        r = next_rune
        if r == '\\'.ord
          r = next_rune
          next if r != EOF_RUNE && r != '\n'.ord
          return errorf("unterminated quoted string")
        end
        return errorf("unterminated quoted string") if r == EOF_RUNE || r == '\n'.ord
        break if r == '"'.ord
      end
      emit(ItemType::String)
    end

    private def lex_raw_quote : State?
      loop do
        r = next_rune
        return errorf("unterminated raw quoted string") if r == EOF_RUNE
        break if r == '`'.ord
      end
      emit(ItemType::RawString)
    end
  end
end
