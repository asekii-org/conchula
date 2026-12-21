module Gum::GoTemplate
  # Go's comparison kinds of a value.
  private enum Kind
    Invalid
    Bool
    Int
    Float
    String
    Uint
  end

  # Go's builtin template functions over the values templates produce.
  module Builtins
    def self.kind(v : Value) : Kind
      case v
      in Nil     then Kind::Invalid
      in Bool    then Kind::Bool
      in Int64   then Kind::Int
      in UInt8   then Kind::Uint
      in Float64 then Kind::Float
      in String  then Kind::String
      end
    end

    # Returns whether *a* equals any of *others*.
    def self.eq(a : Value, others : Array(Value)) : Bool
      raise CallError.new("missing argument for comparison") if others.empty?
      k1 = kind(a)
      others.any? do |b|
        k2 = kind(b)
        if k1 != k2
          if k1.int? && k2.uint?
            a.as(Int64) >= 0 && a.as(Int64) == b.as(UInt8)
          elsif k1.uint? && k2.int?
            b.as(Int64) >= 0 && a.as(UInt8) == b.as(Int64)
          else
            if !a.nil? && !b.nil?
              raise CallError.new("incompatible types for comparison: #{GoFmt.type_name(a)} and #{GoFmt.type_name(b)}")
            end
            false
          end
        else
          a == b
        end
      end
    end

    # Returns whether *a* is less than *b*.
    def self.lt(a : Value, b : Value) : Bool
      k1 = kind(a)
      k2 = kind(b)
      raise CallError.new("invalid type for comparison") if k1.invalid? || k2.invalid?
      if k1 != k2
        if k1.int? && k2.uint?
          a.as(Int64) < 0 || a.as(Int64) < b.as(UInt8)
        elsif k1.uint? && k2.int?
          b.as(Int64) >= 0 && a.as(UInt8) < b.as(Int64)
        else
          raise CallError.new("incompatible types for comparison: #{GoFmt.type_name(a)} and #{GoFmt.type_name(b)}")
        end
      else
        case a
        when Bool    then raise CallError.new("invalid type for comparison")
        when Int64   then a < b.as(Int64)
        when UInt8   then a < b.as(UInt8)
        when Float64 then a < b.as(Float64)
        when String  then a < b.as(String)
        else              false
        end
      end
    end

    # Returns the single string argument as is, else the arguments printed by `fmt.Sprint`.
    def self.eval_args(args : Array(Value)) : String
      return args[0].as(String) if args.size == 1 && args[0].is_a?(String)
      GoFmt.sprint(args.map { |a| a.nil? ? "<no value>".as(Value) : a })
    end

    def self.index_arg(index : Value, cap : Int32) : Int32
      x = case index
          when Int64 then index
          when UInt8 then index.to_i64
          when Nil   then raise CallError.new("cannot index slice/array with nil")
          else            raise CallError.new("cannot index slice/array with type #{GoFmt.type_name(index)}")
          end
      raise CallError.new("index out of range: #{x}") if x < 0 || x > cap
      x.to_i32
    end

    def self.index(item : Value, indexes : Array(Value)) : Value
      raise CallError.new("index of untyped nil") if item.nil?
      indexes.each do |index|
        case item
        when String
          x = index_arg(index, item.bytesize)
          raise CallError.new("reflect: string index out of range") if x >= item.bytesize
          item = item.byte_at(x)
        else
          raise CallError.new("can't index item of type #{GoFmt.type_name(item)}")
        end
      end
      item
    end

    def self.slice(item : Value, indexes : Array(Value)) : Value
      raise CallError.new("slice of untyped nil") if item.nil?
      raise CallError.new("too many slice indexes: #{indexes.size}") if indexes.size > 3
      raise CallError.new("can't slice item of type #{GoFmt.type_name(item)}") unless item.is_a?(String)
      raise CallError.new("cannot 3-index slice a string") if indexes.size == 3
      idx = [0, item.bytesize]
      indexes.each_with_index { |index, i| idx[i] = index_arg(index, item.bytesize) }
      raise CallError.new("invalid slice index: #{idx[0]} > #{idx[1]}") if idx[0] > idx[1]
      item.byte_slice(idx[0], idx[1] - idx[0])
    end

    def self.html(s : String) : String
      String.build do |io|
        s.each_byte do |b|
          case b
          when 0        then io << '\uFFFD'
          when '"'.ord  then io << "&#34;"
          when '\''.ord then io << "&#39;"
          when '&'.ord  then io << "&amp;"
          when '<'.ord  then io << "&lt;"
          when '>'.ord  then io << "&gt;"
          else               io.write_byte(b)
          end
        end
      end
    end

    def self.js(s : String) : String
      String.build do |io|
        s.each_char do |c|
          case c
          when '\\' then io << "\\\\"
          when '\'' then io << "\\'"
          when '"'  then io << "\\\""
          when '<'  then io << "\\u003C"
          when '>'  then io << "\\u003E"
          when '&'  then io << "\\u0026"
          when '='  then io << "\\u003D"
          else
            if c.ord < 0x20
              io << "\\u00" << c.ord.to_s(16).upcase.rjust(2, '0')
            elsif c.ord < 0x80 || GoUnicode.print?(c)
              io << c
            else
              io << "\\u" << c.ord.to_s(16).upcase.rjust(4, '0')
            end
          end
        end
      end
    end

    def self.url_query(s : String) : String
      String.build do |io|
        s.each_byte do |b|
          c = b.chr
          if c.ascii_alphanumeric? || c.in?('-', '_', '.', '~')
            io << c
          elsif c == ' '
            io << '+'
          else
            io << '%' << b.to_s(16).upcase.rjust(2, '0')
          end
        end
      end
    end
  end

  private def self.fn(params : Array(Param), variadic : Param? = nil, &body : Array(Value) -> Value) : Function
    Function.new(params, variadic, body)
  end

  ANY = Param::Any
  STR = Param::String

  # Go's predefined template functions; `and`, `or` and `call` are evaluated by the executor.
  BUILTINS = {
    "and"      => fn([ANY], ANY) { |a| a.last },
    "or"       => fn([ANY], ANY) { |a| a.last },
    "call"     => fn([ANY], ANY) { |a| a.first },
    "html"     => fn(Array(Param).new, ANY) { |a| Builtins.html(Builtins.eval_args(a)).as(Value) },
    "index"    => fn([ANY], ANY) { |a| Builtins.index(a[0], a[1..]) },
    "slice"    => fn([ANY], ANY) { |a| Builtins.slice(a[0], a[1..]) },
    "js"       => fn(Array(Param).new, ANY) { |a| Builtins.js(Builtins.eval_args(a)).as(Value) },
    "len"      => fn([ANY]) do |a|
      v = a[0]
      raise CallError.new("reflect: call of reflect.Value.Type on zero Value") if v.nil?
      raise CallError.new("len of type #{GoFmt.type_name(v)}") unless v.is_a?(String)
      v.bytesize.to_i64.as(Value)
    end,
    "not"      => fn([ANY]) { |a| (!GoTemplate.truth(a[0])).as(Value) },
    "print"    => fn(Array(Param).new, ANY) { |a| GoFmt.sprint(a).as(Value) },
    "printf"   => fn([STR], ANY) { |a| GoFmt.sprintf(a[0].as(String), a[1..]).as(Value) },
    "println"  => fn(Array(Param).new, ANY) { |a| GoFmt.sprintln(a).as(Value) },
    "urlquery" => fn(Array(Param).new, ANY) { |a| Builtins.url_query(Builtins.eval_args(a)).as(Value) },
    "eq"       => fn([ANY], ANY) { |a| Builtins.eq(a[0], a[1..]).as(Value) },
    "ne"       => fn([ANY, ANY]) { |a| (!Builtins.eq(a[0], [a[1]])).as(Value) },
    "lt"       => fn([ANY, ANY]) { |a| Builtins.lt(a[0], a[1]).as(Value) },
    "le"       => fn([ANY, ANY]) { |a| (Builtins.lt(a[0], a[1]) || Builtins.eq(a[0], [a[1]])).as(Value) },
    "gt"       => fn([ANY, ANY]) { |a| (!(Builtins.lt(a[0], a[1]) || Builtins.eq(a[0], [a[1]]))).as(Value) },
    "ge"       => fn([ANY, ANY]) { |a| (!Builtins.lt(a[0], a[1])).as(Value) },
  }
end
