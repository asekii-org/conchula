module Conchula::Commands
  # `conchula man`: prints the roff man page of the command tree, as mango-kong builds it.
  module Man
    DESCRIPTION = "A TUI toolkit for shell scripts: prompts, styling and pane sessions as commands."
    COPYRIGHT   = "(c) 2022-2024 Charmbracelet, Inc.\nReleased under MIT license."

    def self.run(app : CLI::App) : Nil
      Conchula.stdout << page(Completion.tree(app), Time.local)
    end

    # Returns the man page of *root*, dated *date*.
    def self.page(root : Completion::Node, date : Time) : String
      doc = Roff.new
      doc.raw(%(.TH #{root.app.upcase} 1 "#{date.to_s("%Y-%m-%d")}" "#{root.app}" "#{DESCRIPTION}"))
      doc.section("Name")
      doc.text("#{root.app} - #{DESCRIPTION}")
      doc.section("Synopsis")
      doc.bold(root.app)
      doc.text(" [")
      doc.italic("options...")
      doc.text("] [")
      doc.italic("argument...")
      doc.text("]")
      doc.section("Description")
      build(doc, root)
      doc.section("Copyright")
      doc.text(COPYRIGHT)
      doc.to_s
    end

    private def self.build(doc : Roff, node : Completion::Node) : Nil
      flags = node.flags.sort_by { |f| flag_summary(f) }
      unless flags.empty?
        if node.root?
          doc.section("Options")
          doc.tagged
        else
          doc.tagged
          doc.bold("OPTIONS")
          doc.indent
        end
        flags.each_with_index do |flag, i|
          doc.tagged if i > 0
          name = flag_summary(flag)
          doc.bold(flag.short ? "-#{flag.short}, --#{name}" : "--#{name}")
          doc.end_section
          doc.text(flag.help.tr("\n", " "))
        end
        doc.indent_end unless node.root?
      end

      children = node.visible_children.sort_by(&.summary)
      return if children.empty?
      if node.root?
        doc.section("Commands")
        doc.tagged
      else
        doc.tagged
        doc.bold("COMMANDS")
        doc.indent
      end
      children.each_with_index do |child, i|
        doc.tagged if i > 0
        doc.bold(child.summary)
        doc.indent
        doc.text(child.help)
        doc.indent_end
        build(doc, child)
      end
      doc.indent_end unless node.root?
    end

    # Returns kong's flag summary without the leading dashes: `name`, or `name=PLACEHOLDER`.
    def self.flag_summary(flag : CLI::Flag) : String
      return flag.name if flag.bool?
      "#{flag.name}=#{placeholder(flag)}"
    end

    private def self.placeholder(flag : CLI::Flag) : String
      tail = flag.kind.slice? ? ",..." : ""
      if default = flag.default
        return (flag.kind.string? ? GoFmt.quote(default) : default) + tail
      end
      # kong names the Go type of a scalar flag; slices have no type name and fall back to the flag name.
      if type = flag.type_name || (flag.kind.slice? ? nil : flag.kind.type_name)
        return type.gsub(/(?<=[a-z0-9])(?=[A-Z])/, "-").upcase + tail
      end
      flag.name.upcase + tail
    end

    # A roff document writer, a port of muesli/roff.
    class Roff
      @io = IO::Memory.new
      @last = '\n'

      private def write(text : String) : Nil
        text = text.lchop('\n') if @last == '\n' && text.starts_with?('\n')
        return if text.empty?
        @io << text
        @last = text[-1]
      end

      def raw(text : String) : Nil
        write(text)
      end

      def paragraph : Nil
        write("\n.PP\n")
      end

      def indent(n : Int32 = 4) : Nil
        write("\n.RS #{n}\n")
      end

      def indent_end : Nil
        write("\n.RE\n")
      end

      def tagged : Nil
        write("\n.TP\n")
      end

      def section(title : String) : Nil
        write("\n.SH #{escape_macro(title.upcase)}\n")
      end

      def end_section : Nil
        write("\n")
      end

      def text(text : String) : Nil
        text.split('\n').each_with_index do |line, i|
          paragraph if i > 0
          write(escape_text(line))
        end
      end

      def bold(text : String) : Nil
        write("\\fB")
        text(text)
        write("\\fP")
      end

      def italic(text : String) : Nil
        write("\\fI")
        text(text)
        write("\\fP")
      end

      def to_s(io : IO) : Nil
        io << @io
      end

      private def escape_text(s : String) : String
        s.gsub('\\', "\\e").gsub(".", "\\&.")
      end

      private def escape_macro(s : String) : String
        s.gsub('\\', "\\e").gsub('"', "\\(dq")
      end
    end
  end
end
