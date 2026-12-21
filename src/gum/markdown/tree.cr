require "docutil"

module Gum::Markdown
  # A block of a parsed Markdown document. :nodoc:
  class Node
    enum Kind
      Document
      Paragraph
      Heading
      Rule
      Code
      Quote
      List
      Item
      Table
    end

    getter kind : Kind
    getter children = [] of Node
    property parent : Node? = nil
    property spans = [] of DocUtil::Span
    property level = 0
    property language : String? = nil
    property code = ""
    property? coded = false
    property? ordered = false
    property start = 1
    property aligns = [] of DocUtil::Align
    getter rows = [] of Array(Array(DocUtil::Span))

    def initialize(@kind : Kind)
    end

    # Returns the sibling before this node, or nil.
    def previous : Node?
      siblings = parent.try(&.children) || return nil
      i = siblings.index(&.same?(self)) || return nil
      i > 0 ? siblings[i - 1] : nil
    end

    # Returns the sibling after this node, or nil.
    def next : Node?
      siblings = parent.try(&.children) || return nil
      i = siblings.index(&.same?(self)) || return nil
      siblings[i + 1]?
    end

    # Returns whether a list encloses this node.
    def in_list? : Bool
      node = parent
      while node
        return true if node.kind.list?
        node = node.parent
      end
      false
    end
  end

  # Builds `Node` trees for docutil's Markdown parser. :nodoc:
  class TreeBuilder < DocUtil::Markdown::Builder(Node)
    # Returns the document tree of *input*.
    def self.parse(input : String) : Node
      root = Node.new(:document)
      DocUtil::Markdown::Parser.new(new, root).feed(input)
      root
    end

    def add(parent : Node, child : Node) : Nil
      child.parent = parent
      parent.children << child
    end

    def remove(parent : Node, child : Node) : Nil
      parent.children.reject!(&.same?(child))
      child.parent = nil
    end

    def code(language : String?) : Node
      Node.new(:code).tap(&.language = language)
    end

    def append(block : Node, text : String) : Nil
      block.code += text
      block.coded = true
    end

    def bytesize(block : Node) : Int32
      block.code.bytesize
    end

    def truncate(block : Node, size : Int32) : Nil
      block.code = block.code.byte_slice(0, size)
    end

    def quote : Node
      Node.new(:quote)
    end

    def heading(level : Int32, spans : Array(DocUtil::Span)) : Node
      Node.new(:heading).tap do |n|
        n.level = level
        n.spans = spans
      end
    end

    def rule : Node
      Node.new(:rule)
    end

    def text : Node
      Node.new(:paragraph)
    end

    def text(node : Node, spans : Array(DocUtil::Span)) : Nil
      node.spans = spans
    end

    def list(ordered : Bool, start : Int32) : Node
      Node.new(:list).tap do |n|
        n.ordered = ordered
        n.start = start
      end
    end

    def item(tight : Bool) : Node
      Node.new(:item)
    end

    def tight(list : Node, items : Array(Node), tight : Bool) : Nil
    end

    def table(aligns : Array(DocUtil::Align)) : Node
      Node.new(:table).tap(&.aligns = aligns)
    end

    def add_row(table : Node, cells : Array(Array(DocUtil::Span))) : Nil
      table.rows << cells
    end

    def rows(table : Node) : Int32
      table.rows.size
    end

    def truncate_rows(table : Node, rows : Int32) : Nil
      table.rows.pop(table.rows.size - rows)
    end
  end
end
