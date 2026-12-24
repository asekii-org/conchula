module Conchula::GoTemplate
  # A node of a parsed template; `#to_s` writes it back in template syntax.
  abstract class Node
    getter pos : Int32

    def initialize(@pos : Int32)
    end
  end

  # A sequence of nodes.
  class ListNode < Node
    getter nodes = [] of Node

    def <<(node : Node) : self
      @nodes << node
      self
    end

    def to_s(io : IO) : Nil
      @nodes.each { |n| n.to_s(io) }
    end
  end

  # Plain text outside actions.
  class TextNode < Node
    getter text : String

    def initialize(pos : Int32, @text : String)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << @text
    end
  end

  # A `{{/* comment */}}`.
  class CommentNode < Node
    getter text : String

    def initialize(pos : Int32, @text : String)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << "{{" << @text << "}}"
    end
  end

  # A pipeline with its optional variable declarations.
  class PipeNode < Node
    getter line : Int32
    property? assign = false
    getter decl = [] of VariableNode
    getter cmds = [] of CommandNode

    def initialize(pos : Int32, @line : Int32)
      super(pos)
    end

    def to_s(io : IO) : Nil
      unless @decl.empty?
        @decl.join(io, ", ")
        io << (assign? ? " = " : " := ")
      end
      @cmds.join(io, " | ")
    end
  end

  # An action that prints the value of its pipeline.
  class ActionNode < Node
    getter line : Int32
    getter pipe : PipeNode

    def initialize(pos : Int32, @line : Int32, @pipe : PipeNode)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << "{{" << @pipe << "}}"
    end
  end

  # One command of a pipeline: a function or value with its arguments.
  class CommandNode < Node
    getter args = [] of Node

    def to_s(io : IO) : Nil
      @args.each_with_index do |arg, i|
        io << ' ' if i > 0
        arg.is_a?(PipeNode) ? (io << '(' << arg << ')') : arg.to_s(io)
      end
    end
  end

  # A function name.
  class IdentifierNode < Node
    getter ident : String

    def initialize(pos : Int32, @ident : String)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << @ident
    end
  end

  # A variable with an optional field chain, `$x.a.b`.
  class VariableNode < Node
    getter ident : Array(String)

    def initialize(pos : Int32, name : String)
      super(pos)
      @ident = name.split('.')
    end

    def to_s(io : IO) : Nil
      @ident.join(io, '.')
    end
  end

  # The cursor `.`.
  class DotNode < Node
    def to_s(io : IO) : Nil
      io << '.'
    end
  end

  # The untyped `nil`.
  class NilNode < Node
    def to_s(io : IO) : Nil
      io << "nil"
    end
  end

  # A field chain on the cursor, `.a.b`.
  class FieldNode < Node
    getter ident : Array(String)

    def initialize(pos : Int32, name : String)
      super(pos)
      @ident = name.lchop('.').split('.')
    end

    def to_s(io : IO) : Nil
      @ident.each { |id| io << '.' << id }
    end
  end

  # A field chain on a term, `(x).a.b`.
  class ChainNode < Node
    getter node : Node
    getter field = [] of String

    def initialize(pos : Int32, @node : Node)
      super(pos)
    end

    def add(name : String) : Nil
      @field << name.lchop('.')
    end

    def to_s(io : IO) : Nil
      @node.is_a?(PipeNode) ? (io << '(' << @node << ')') : @node.to_s(io)
      @field.each { |f| io << '.' << f }
    end
  end

  # A `true` or `false` constant.
  class BoolNode < Node
    getter value : Bool

    def initialize(pos : Int32, @value : Bool)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << @value
    end
  end

  # A numeric constant with the Go types it can represent.
  class NumberNode < Node
    getter text : String
    property? int = false
    property? uint = false
    property? float = false
    property int64 = 0_i64
    property uint64 = 0_u64
    property float64 = 0.0

    def initialize(pos : Int32, @text : String)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << @text
    end
  end

  # A string constant.
  class StringNode < Node
    getter quoted : String
    getter text : String

    def initialize(pos : Int32, @quoted : String, @text : String)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << @quoted
    end
  end

  # An `{{end}}`; only seen while parsing.
  class EndNode < Node
    def to_s(io : IO) : Nil
      io << "{{end}}"
    end
  end

  # An `{{else}}`; only seen while parsing.
  class ElseNode < Node
    getter line : Int32

    def initialize(pos : Int32, @line : Int32)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << "{{else}}"
    end
  end

  # An `{{if}}`, `{{range}}` or `{{with}}` block.
  class BranchNode < Node
    enum Kind
      If
      Range
      With
    end

    getter kind : Kind
    getter line : Int32
    getter pipe : PipeNode
    getter list : ListNode
    getter else_list : ListNode?

    def initialize(@kind : Kind, pos : Int32, @line : Int32, @pipe : PipeNode, @list : ListNode, @else_list : ListNode?)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << "{{" << @kind.to_s.downcase << ' ' << @pipe << "}}" << @list
      @else_list.try { |e| io << "{{else}}" << e }
      io << "{{end}}"
    end
  end

  # A `{{break}}` inside a range.
  class BreakNode < Node
    def to_s(io : IO) : Nil
      io << "{{break}}"
    end
  end

  # A `{{continue}}` inside a range.
  class ContinueNode < Node
    def to_s(io : IO) : Nil
      io << "{{continue}}"
    end
  end

  # A `{{template "name" pipeline}}` invocation.
  class TemplateNode < Node
    getter line : Int32
    getter name : String
    getter pipe : PipeNode?

    def initialize(pos : Int32, @line : Int32, @name : String, @pipe : PipeNode?)
      super(pos)
    end

    def to_s(io : IO) : Nil
      io << "{{template " << GoFmt.quote(@name)
      @pipe.try { |p| io << ' ' << p }
      io << "}}"
    end
  end
end
