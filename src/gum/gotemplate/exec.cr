module Gum::GoTemplate
  alias Value = GoFmt::Arg

  # Raised by a template function; its message follows `error calling NAME: `.
  class CallError < Exception
  end

  # The argument types a function parameter accepts.
  enum Param
    # Any value, nil included (Go `any` or `reflect.Value`).
    Any
    # A Go `string`.
    String
  end

  # A template function: its fixed parameters, the type of its variadic tail and its body.
  record Function, params : Array(Param), variadic : Param?, body : Proc(Array(Value), Value)

  # Marks the absence of a piped-in final argument.
  struct Missing
  end

  private class BreakSignal < Exception
  end

  private class ContinueSignal < Exception
  end

  private alias Final = Value | Missing

  # A parsed set of templates with their functions, a port of Go's `text/template`.
  class Template
    MAX_EXEC_DEPTH = 100_000

    getter name : String
    @trees = {} of String => Tree

    # Parses *text* as the template *name*, with *functions* besides the builtins.
    #
    # Raises `Error` with Go's message, `template: NAME:LINE: ...`, on a syntax error.
    def initialize(@name : String, text : String, @functions : Hash(String, Function) = {} of String => Function)
      names = Set(String).new(@functions.keys)
      names.concat(BUILTINS.keys)
      Tree.parse(@name, text, names, @trees)
    end

    # Returns the output of the template run with *data* as the cursor.
    #
    # Raises `Error` with Go's message, `template: NAME:LINE:COL: executing ...`, when execution fails.
    def execute(data : Value = nil) : String
      String.build do |io|
        tree = @trees[@name]?
        state = State.new(self, tree, io, data)
        state.errorf("#{GoFmt.quote(@name)} is an incomplete or empty template") unless tree.try(&.root)
        state.run(data)
      end
    end

    protected def lookup(name : String) : Tree?
      @trees[name]?.try { |t| t.root ? t : nil }
    end

    protected def function(name : String) : {Function, Bool}?
      if f = @functions[name]?
        {f, false}
      elsif f = BUILTINS[name]?
        {f, true}
      end
    end
  end

  # The execution of one template, a port of Go's `text/template` state.
  private class State
    @node : Node? = nil
    @vars : Array({String, Value})
    @depth = 0

    def initialize(@template : Template, @tree : Tree?, @io : IO, dot : Value)
      @vars = [{"$", dot.as(Value)}]
    end

    def run(dot : Value) : Nil
      root = @tree.try(&.root) || return
      walk(dot, root)
    rescue BreakSignal | ContinueSignal
    end

    def errorf(message : String) : NoReturn
      name = @tree.try(&.name) || @template.name
      if (node = @node) && (tree = @tree)
        text = tree.text.byte_slice(0, node.pos)
        newline = text.to_slice.rindex('\n'.ord.to_u8)
        column = newline ? node.pos - newline - 1 : node.pos
        line = 1 + text.count('\n')
        raise Error.new("template: #{tree.parse_name}:#{line}:#{column}: executing #{GoFmt.quote(name)} at <#{node}>: #{message}")
      end
      raise Error.new("template: #{name}: #{message}")
    end

    private def at(node : Node) : Nil
      @node = node
    end

    private def mark : Int32
      @vars.size
    end

    private def pop(mark : Int32) : Nil
      @vars.pop(@vars.size - mark)
    end

    private def set_var(name : String, value : Value) : Nil
      (@vars.size - 1).downto(0) do |i|
        if @vars[i][0] == name
          @vars[i] = {name, value}
          return
        end
      end
      errorf("undefined variable: #{name}")
    end

    private def set_top_var(n : Int32, value : Value) : Nil
      @vars[@vars.size - n] = {@vars[@vars.size - n][0], value}
    end

    private def var_value(name : String) : Value
      (@vars.size - 1).downto(0) do |i|
        return @vars[i][1] if @vars[i][0] == name
      end
      errorf("undefined variable: #{name}")
    end

    private def walk(dot : Value, node : Node) : Nil
      at(node)
      case node
      when ActionNode
        value = eval_pipeline(dot, node.pipe)
        print_value(node, value) if node.pipe.decl.empty?
      when BreakNode    then raise BreakSignal.new
      when ContinueNode then raise ContinueSignal.new
      when CommentNode
      when BranchNode
        node.kind.range? ? walk_range(dot, node) : walk_if_or_with(dot, node)
      when ListNode     then node.nodes.each { |n| walk(dot, n) }
      when TemplateNode then walk_template(dot, node)
      when TextNode     then @io << node.text
      else                   errorf("unknown node: #{node}")
      end
    end

    private def walk_if_or_with(dot : Value, node : BranchNode) : Nil
      saved = mark
      value = eval_pipeline(dot, node.pipe)
      if GoTemplate.truth(value)
        walk(node.kind.with? ? value : dot, node.list)
      elsif else_list = node.else_list
        walk(dot, else_list)
      end
    ensure
      pop(saved) if saved
    end

    private def walk_range(dot : Value, node : BranchNode) : Nil
      at(node)
      saved = mark
      value = eval_pipeline(dot, node.pipe)
      inner = mark
      ran = false
      begin
        case value
        when Int64, UInt8
          errorf("can't use #{GoFmt.to_s(value)} to iterate over more than one variable") if node.pipe.decl.size > 1
          value.times do |i|
            ran = true
            iteration(node, inner, nil, value.is_a?(UInt8) ? i.to_u8 : i.to_i64)
          end
        when Nil
        else
          errorf("range can't iterate over #{GoFmt.to_s(value)}")
        end
      rescue BreakSignal
        ran = true
      end
      if !ran && (else_list = node.else_list)
        walk(dot, else_list)
      end
    ensure
      pop(saved) if saved
    end

    private def iteration(node : BranchNode, inner : Int32, index : Value, elem : Value) : Nil
      decl = node.pipe.decl
      unless decl.empty?
        if node.pipe.assign?
          set_var(decl[0].ident[0], decl.size > 1 ? index : elem)
        else
          set_top_var(1, elem)
        end
      end
      if decl.size > 1
        node.pipe.assign? ? set_var(decl[1].ident[0], elem) : set_top_var(2, index)
      end
      walk(elem, node.list)
    rescue ContinueSignal
    ensure
      pop(inner)
    end

    private def walk_template(dot : Value, node : TemplateNode) : Nil
      at(node)
      tree = @template.lookup(node.name) || errorf("template #{GoFmt.quote(node.name)} not defined")
      errorf("exceeded maximum template depth (#{Template::MAX_EXEC_DEPTH})") if @depth == Template::MAX_EXEC_DEPTH
      dot = eval_pipeline(dot, node.pipe)
      saved = {@tree, @vars, @depth}
      @tree = tree
      @vars = [{"$", dot.as(Value)}]
      @depth += 1
      begin
        walk(dot, tree.root.not_nil!)
      ensure
        @tree, @vars, @depth = saved
      end
    end

    private def eval_pipeline(dot : Value, pipe : PipeNode?) : Value
      return nil unless pipe
      at(pipe)
      value : Final = Missing.new
      pipe.cmds.each { |cmd| value = eval_command(dot, cmd, value) }
      result = value.is_a?(Missing) ? nil : value
      pipe.decl.each do |variable|
        pipe.assign? ? set_var(variable.ident[0], result) : @vars << {variable.ident[0], result}
      end
      result
    end

    private def not_a_function(args : Array(Node), final : Final) : Nil
      errorf("can't give argument to non-function #{args[0]}") if args.size > 1 || !final.is_a?(Missing)
    end

    private def eval_command(dot : Value, cmd : CommandNode, final : Final) : Value
      first = cmd.args[0]
      case first
      when FieldNode      then return eval_field_node(dot, first, cmd.args, final)
      when ChainNode      then return eval_chain_node(dot, first, cmd.args, final)
      when IdentifierNode then return eval_function(dot, first, cmd, cmd.args, final)
      when PipeNode
        not_a_function(cmd.args, final)
        return eval_pipeline(dot, first)
      when VariableNode then return eval_variable_node(dot, first, cmd.args, final)
      end
      at(first)
      not_a_function(cmd.args, final)
      case first
      when BoolNode   then first.value
      when DotNode    then dot
      when NilNode    then errorf("nil is not a command")
      when NumberNode then ideal_constant(first)
      when StringNode then first.text
      else                 errorf("can't evaluate command #{GoFmt.quote(first.to_s)}")
      end
    end

    private def ideal_constant(constant : NumberNode) : Value
      at(constant)
      text = constant.text
      hex_int = text.size > 2 && text[0] == '0' && text[1].downcase == 'x' && !text.matches?(/[pP]/)
      if constant.float? && !hex_int && !text.starts_with?('\'') && text.matches?(/[.eEpP]/)
        constant.float64
      elsif constant.int?
        constant.int64
      elsif constant.uint?
        errorf("#{text} overflows int")
      end
    end

    private def eval_field_node(dot : Value, field : FieldNode, args : Array(Node)?, final : Final) : Value
      at(field)
      eval_field_chain(dot, dot, field, field.ident, args, final)
    end

    private def eval_chain_node(dot : Value, chain : ChainNode, args : Array(Node)?, final : Final) : Value
      at(chain)
      errorf("internal error: no fields in evalChainNode") if chain.field.empty?
      errorf("indirection through explicit nil in #{chain}") if chain.node.is_a?(NilNode)
      receiver = eval_arg(dot, Param::Any, chain.node)
      eval_field_chain(dot, receiver, chain, chain.field, args, final)
    end

    private def eval_variable_node(dot : Value, variable : VariableNode, args : Array(Node)?, final : Final) : Value
      at(variable)
      value = var_value(variable.ident[0])
      if variable.ident.size == 1
        not_a_function(args, final) if args
        return value
      end
      eval_field_chain(dot, value, variable, variable.ident[1..], args, final)
    end

    private def eval_field_chain(dot : Value, receiver : Value, node : Node, ident : Array(String), args : Array(Node)?, final : Final) : Value
      ident[0...-1].each { |name| receiver = eval_field(name, receiver) }
      eval_field(ident[-1], receiver)
    end

    # Data is never more than a basic value, so fields exist only on nil, where they are missing.
    private def eval_field(name : String, receiver : Value) : Value
      return nil if receiver.nil?
      errorf("can't evaluate field #{name} in type #{GoFmt.type_name(receiver)}")
    end

    private def eval_function(dot : Value, node : IdentifierNode, cmd : Node, args : Array(Node)?, final : Final) : Value
      at(node)
      function, builtin = @template.function(node.ident) || errorf("#{GoFmt.quote(node.ident)} is not a defined function")
      eval_call(dot, function, builtin, cmd, node.ident, args, final)
    end

    private def eval_call(dot : Value, function : Function, builtin : Bool, node : Node, name : String, args : Array(Node)?, final : Final) : Value
      args = args ? args[1..] : [] of Node
      count = args.size + (final.is_a?(Missing) ? 0 : 1)
      fixed = function.params.size
      if function.variadic
        errorf("wrong number of args for #{name}: want at least #{fixed} got #{args.size}") if count < fixed
      elsif count != fixed
        errorf("wrong number of args for #{name}: want #{fixed} got #{count}")
      end

      if builtin && (name == "and" || name == "or")
        value : Value = nil
        args.each do |arg|
          value = eval_arg(dot, function.params[0], arg)
          return value if GoTemplate.truth(value) == (name == "or")
        end
        value = validate(final, function.params[0]) unless final.is_a?(Missing)
        return value
      end

      argv = [] of Value
      args.each_with_index do |arg, i|
        argv << eval_arg(dot, i < fixed ? function.params[i] : function.variadic.not_nil!, arg)
      end
      unless final.is_a?(Missing)
        param = if variadic = function.variadic
                  count - 1 < fixed ? function.params[count - 1] : variadic
                else
                  function.params.last
                end
        argv << validate(final, param)
      end

      if builtin && name == "call"
        callee = args.empty? ? (final.is_a?(Missing) ? "" : GoFmt.to_s(final)) : args[0].to_s
        at(node)
        errorf("error calling call: #{argv[0].nil? ? "call of nil" : "non-function #{callee} of type #{GoFmt.type_name(argv[0])}"}")
      end

      begin
        function.body.call(argv)
      rescue e : CallError
        at(node)
        errorf("error calling #{name}: #{e.message}")
      end
    end

    private def validate(value : Value, param : Param) : Value
      return value if param.any?
      errorf("invalid value; expected string") if value.nil?
      errorf("wrong type for value; expected string; got #{GoFmt.type_name(value)}") unless value.is_a?(String)
      value
    end

    private def eval_arg(dot : Value, param : Param, node : Node) : Value
      at(node)
      case node
      when DotNode
        return validate(dot, param)
      when NilNode
        return nil if param.any?
        errorf("cannot assign nil to string")
      when FieldNode      then return validate(eval_field_node(dot, node, [node] of Node, Missing.new), param)
      when VariableNode   then return validate(eval_variable_node(dot, node, nil, Missing.new), param)
      when PipeNode       then return validate(eval_pipeline(dot, node), param)
      when IdentifierNode then return validate(eval_function(dot, node, node, nil, Missing.new), param)
      when ChainNode      then return validate(eval_chain_node(dot, node, nil, Missing.new), param)
      end
      if param.string?
        return node.text if node.is_a?(StringNode)
        errorf("expected string; found #{node}")
      end
      case node
      when BoolNode   then node.value
      when NumberNode then ideal_constant(node)
      when StringNode then node.text
      else                 errorf("can't handle assignment of #{node} to empty interface argument")
      end
    end

    private def print_value(node : Node, value : Value) : Nil
      at(node)
      value.nil? ? (@io << "<no value>") : (@io << GoFmt.to_s(value))
    end
  end

  # Returns whether *value* counts as true in `if`, `with`, `and`, `or` and `not`.
  def self.truth(value : Value) : Bool
    case value
    in Nil              then false
    in Bool             then value
    in Int64, UInt8     then value != 0
    in Float64          then value != 0
    in String           then !value.empty?
    end
  end
end
