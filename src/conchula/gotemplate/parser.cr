module Conchula::GoTemplate
  # A parsed template, a port of Go's `text/template/parse.Tree`.
  class Tree
    MAX_STACK_DEPTH = 10_000

    getter name : String
    getter parse_name : String
    getter text : String
    getter root : ListNode? = nil

    @lex : Lexer
    @token = Array(Item).new(3) { Item.new(ItemType::EOF, 0, "", 0) }
    @peek_count = 0
    @vars = ["$"]
    @action_line = 0
    @range_depth = 0
    @stack_depth = 0

    # Parses *text* into *trees*, adding the top-level template *name* and every `define`d one.
    #
    # Raises `Error` with Go's message on a syntax error or an unknown function.
    def self.parse(name : String, text : String, functions : Set(String), trees : Hash(String, Tree)) : Nil
      lexer = Lexer.new(text)
      lexer.break_ok = !functions.includes?("break")
      lexer.continue_ok = !functions.includes?("continue")
      new(name, name, text, lexer, functions, trees).parse_top
    end

    protected def initialize(@name : String, @parse_name : String, @text : String, @lex : Lexer,
                             @functions : Set(String), @trees : Hash(String, Tree))
    end

    # Returns whether *node* holds nothing but comments and blank text.
    def self.empty?(node : Node?) : Bool
      case node
      when Nil, CommentNode then true
      when ListNode         then node.nodes.all? { |n| empty?(n) }
      when TextNode         then node.text.strip.empty?
      else                       false
      end
    end

    private def next_token : Item
      if @peek_count > 0
        @peek_count -= 1
      else
        @token[0] = @lex.next_item
      end
      @token[@peek_count]
    end

    private def backup : Nil
      @peek_count += 1
    end

    private def backup2(t1 : Item) : Nil
      @token[1] = t1
      @peek_count = 2
    end

    private def backup3(t2 : Item, t1 : Item) : Nil
      @token[1] = t1
      @token[2] = t2
      @peek_count = 3
    end

    private def peek : Item
      return @token[@peek_count - 1] if @peek_count > 0
      @peek_count = 1
      @token[0] = @lex.next_item
    end

    private def next_non_space : Item
      loop do
        token = next_token
        return token unless token.type.space?
      end
    end

    private def peek_non_space : Item
      token = next_non_space
      backup
      token
    end

    private def errorf(message : String) : NoReturn
      @root = nil
      raise Error.new("template: #{@parse_name}:#{@token[0].line}: #{message}")
    end

    private def expect(expected : ItemType, context : String) : Item
      token = next_non_space
      unexpected(token, context) unless token.type == expected
      token
    end

    private def expect_one_of(a : ItemType, b : ItemType, context : String) : Item
      token = next_non_space
      unexpected(token, context) unless token.type == a || token.type == b
      token
    end

    private def unexpected(token : Item, context : String) : NoReturn
      if token.type.error?
        extra = ""
        if @action_line != 0 && @action_line != token.line
          extra = " in action started at #{@parse_name}:#{@action_line}"
          extra = extra.lchop(" in action") if token.val.ends_with?(" action")
        end
        errorf("#{token}#{extra}")
      end
      errorf("unexpected #{token} in #{context}")
    end

    private def add : Nil
      tree = @trees[@name]?
      if tree.nil? || Tree.empty?(tree.root)
        @trees[@name] = self
        return
      end
      errorf("template: multiple definition of template #{GoFmt.quote(@name)}") unless Tree.empty?(@root)
    end

    protected def parse_top : Nil
      root = @root = ListNode.new(peek.pos)
      until peek.type.eof?
        if peek.type.left_delim?
          delim = next_token
          if next_non_space.type.define?
            Tree.new("definition", @parse_name, @text, @lex, @functions, @trees).parse_definition
            next
          end
          backup2(delim)
        end
        n = text_or_action
        errorf("unexpected #{n}") if n.is_a?(EndNode) || n.is_a?(ElseNode)
        root << n
      end
      add
    end

    protected def parse_definition : Nil
      context = "define clause"
      name = expect_one_of(ItemType::String, ItemType::RawString, context)
      @name = unquote(name.val)
      expect(ItemType::RightDelim, context)
      @root, last = item_list
      errorf("unexpected #{last} in #{context}") unless last.is_a?(EndNode)
      add
    end

    private def item_list : {ListNode, Node}
      list = ListNode.new(peek_non_space.pos)
      until peek_non_space.type.eof?
        n = text_or_action
        return {list, n} if n.is_a?(EndNode) || n.is_a?(ElseNode)
        list << n
      end
      errorf("unexpected EOF")
    end

    private def text_or_action : Node
      token = next_non_space
      case token.type
      when .text?
        TextNode.new(token.pos, token.val)
      when .left_delim?
        @action_line = token.line
        begin
          action
        ensure
          @action_line = 0
        end
      when .comment?
        CommentNode.new(token.pos, token.val)
      else
        unexpected(token, "input")
      end
    end

    private def action : Node
      token = next_non_space
      case token.type
      when .block?    then return block_control
      when .break?    then return break_control(token, "{{break}}") { |pos| BreakNode.new(pos) }
      when .continue? then return break_control(token, "{{continue}}") { |pos| ContinueNode.new(pos) }
      when .else?     then return else_control
      when .end?      then return EndNode.new(expect(ItemType::RightDelim, "end").pos)
      when .if?       then return control(BranchNode::Kind::If)
      when .range?    then return control(BranchNode::Kind::Range)
      when .template? then return template_control
      when .with?     then return control(BranchNode::Kind::With)
      end
      backup
      token = peek
      ActionNode.new(token.pos, token.line, pipeline("command", ItemType::RightDelim))
    end

    private def break_control(token : Item, context : String, & : Int32 -> Node) : Node
      after = next_non_space
      unexpected(after, context) unless after.type.right_delim?
      errorf("#{context} outside {{range}}") if @range_depth == 0
      yield token.pos
    end

    private def pipeline(context : String, finish : ItemType) : PipeNode
      token = peek_non_space
      pipe = PipeNode.new(token.pos, token.line)
      loop do
        v = peek_non_space
        break unless v.type.variable?
        next_token
        after_variable = peek
        following = peek_non_space
        if following.type.assign? || following.type.declare?
          pipe.assign = following.type.assign?
          next_non_space
          pipe.decl << VariableNode.new(v.pos, v.val)
          @vars << v.val
          break
        elsif following.type.char? && following.val == ","
          next_non_space
          pipe.decl << VariableNode.new(v.pos, v.val)
          @vars << v.val
          if context == "range" && pipe.decl.size < 2
            case peek_non_space.type
            when .variable?, .right_delim?, .right_paren? then next
            else                                               errorf("range can only initialize variables")
            end
          end
          errorf("too many declarations in #{context}")
        elsif after_variable.type.space?
          backup3(v, after_variable)
        else
          backup2(v)
        end
        break
      end
      loop do
        token = next_non_space
        case token.type
        when finish
          check_pipeline(pipe, context)
          return pipe
        when .bool?, .char_constant?, .complex?, .dot?, .field?, .identifier?, .number?, ItemType::Nil,
             .raw_string?, .string?, .variable?, .left_paren?
          backup
          pipe.cmds << command
        else
          unexpected(token, context)
        end
      end
    end

    private def check_pipeline(pipe : PipeNode, context : String) : Nil
      errorf("missing value for #{context}") if pipe.cmds.empty?
      pipe.cmds[1..].each_with_index do |c, i|
        case c.args[0]
        when BoolNode, DotNode, NilNode, NumberNode, StringNode
          errorf("non executable command in pipeline stage #{i + 2}")
        end
      end
    end

    private def control(kind : BranchNode::Kind) : Node
      context = kind.to_s.downcase
      vars = @vars.size
      begin
        pipe = pipeline(context, ItemType::RightDelim)
        @range_depth += 1 if kind.range?
        list, last = item_list
        @range_depth -= 1 if kind.range?
        else_list = nil
        if last.is_a?(ElseNode)
          if (kind.if? && peek.type.if?) || (kind.with? && peek.type.with?)
            next_token
            else_list = ListNode.new(last.pos) << control(kind)
          else
            else_list, last = item_list
            errorf("expected end; found #{last}") unless last.is_a?(EndNode)
          end
        end
        BranchNode.new(kind, pipe.pos, pipe.line, pipe, list, else_list)
      ensure
        @vars = @vars[0, vars]
      end
    end

    private def else_control : Node
      following = peek_non_space
      return ElseNode.new(following.pos, following.line) if following.type.if? || following.type.with?
      token = expect(ItemType::RightDelim, "else")
      ElseNode.new(token.pos, token.line)
    end

    private def block_control : Node
      context = "block clause"
      token = next_non_space
      name = template_name(token, context)
      pipe = pipeline(context, ItemType::RightDelim)
      block = Tree.new(name, @parse_name, @text, @lex, @functions, @trees)
      block.parse_block(context)
      TemplateNode.new(token.pos, token.line, name, pipe)
    end

    protected def parse_block(context : String) : Nil
      @root, last = item_list
      errorf("unexpected #{last} in #{context}") unless last.is_a?(EndNode)
      add
    end

    private def template_control : Node
      context = "template clause"
      token = next_non_space
      name = template_name(token, context)
      pipe = nil
      unless next_non_space.type.right_delim?
        backup
        pipe = pipeline(context, ItemType::RightDelim)
      end
      TemplateNode.new(token.pos, token.line, name, pipe)
    end

    private def template_name(token : Item, context : String) : String
      unexpected(token, context) unless token.type.string? || token.type.raw_string?
      unquote(token.val)
    end

    private def command : CommandNode
      cmd = CommandNode.new(peek_non_space.pos)
      loop do
        peek_non_space
        if operand = self.operand
          cmd.args << operand
        end
        token = next_token
        case token.type
        when .space?                      then next
        when .right_delim?, .right_paren? then backup
        when .pipe?
        else unexpected(token, "operand")
        end
        break
      end
      errorf("empty command") if cmd.args.empty?
      cmd
    end

    protected def operand : Node?
      node = term || return
      if peek.type.field?
        chain = ChainNode.new(peek.pos, node)
        while peek.type.field?
          chain.add(next_token.val)
        end
        case node
        when FieldNode    then node = FieldNode.new(chain.pos, chain.to_s)
        when VariableNode then node = VariableNode.new(chain.pos, chain.to_s)
        when BoolNode, StringNode, NumberNode, NilNode, DotNode
          errorf("unexpected . after term #{GoFmt.quote(node.to_s)}")
        else node = chain
        end
      end
      node
    end

    private def term : Node?
      token = next_non_space
      case token.type
      when .identifier?
        errorf("function #{GoFmt.quote(token.val)} not defined") unless @functions.includes?(token.val)
        IdentifierNode.new(token.pos, token.val)
      when .dot?         then DotNode.new(token.pos)
      when ItemType::Nil then NilNode.new(token.pos)
      when .variable?    then use_var(token.pos, token.val)
      when .field?       then FieldNode.new(token.pos, token.val)
      when .bool?        then BoolNode.new(token.pos, token.val == "true")
      when .char_constant?, .complex?, .number?
        number(token)
      when .left_paren?
        errorf("max expression depth exceeded") if @stack_depth >= MAX_STACK_DEPTH
        @stack_depth += 1
        begin
          pipeline("parenthesized pipeline", ItemType::RightParen)
        ensure
          @stack_depth -= 1
        end
      when .string?, .raw_string?
        StringNode.new(token.pos, token.val, unquote(token.val))
      else
        backup
        nil
      end
    end

    private def use_var(pos : Int32, name : String) : Node
      v = VariableNode.new(pos, name)
      errorf("undefined variable #{GoFmt.quote(v.ident[0])}") unless @vars.includes?(v.ident[0])
      v
    end

    private def unquote(quoted : String) : String
      GoStrconv.unquote(quoted) || errorf("invalid syntax")
    end

    private def number(token : Item) : NumberNode
      text = token.val
      n = NumberNode.new(token.pos, text)
      if token.type.char_constant?
        char, tail = GoStrconv.unquote_char(text[1..], '\'') || errorf("invalid syntax")
        errorf("malformed character constant: #{text}") unless tail == "'"
        n.int64 = char.ord.to_i64
        n.uint64 = char.ord.to_u64
        n.float64 = char.ord.to_f
        n.int = n.uint = n.float = true
        return n
      end
      errorf("complex constants are not supported: #{GoFmt.quote(text)}") if token.type.complex? || text.ends_with?('i')
      if u = GoStrconv.parse_uint(text)
        n.uint = true
        n.uint64 = u
      end
      if i = GoStrconv.parse_int(text)
        n.int = true
        n.int64 = i
        if i == 0
          n.uint = true
          n.uint64 = 0
        end
      end
      if n.int?
        n.float = true
        n.float64 = n.int64.to_f
      elsif n.uint?
        n.float = true
        n.float64 = n.uint64.to_f
      elsif f = GoStrconv.parse_float(text)
        errorf("integer overflow: #{GoFmt.quote(text)}") unless text.matches?(/[.eEpP]/)
        n.float = true
        n.float64 = f
        if !n.int? && f.finite? && f.abs < 9.3e18 && f.to_i64.to_f == f
          n.int = true
          n.int64 = f.to_i64
        end
        if !n.uint? && f.finite? && f >= 0 && f < 1.8e19 && f.to_u64.to_f == f
          n.uint = true
          n.uint64 = f.to_u64
        end
      end
      errorf("illegal number syntax: #{GoFmt.quote(text)}") unless n.int? || n.uint? || n.float?
      n
    end
  end
end
