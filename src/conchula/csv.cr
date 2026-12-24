module Conchula
  # CSV reading and writing with Go's `encoding/csv` rules.
  module GoCSV
    # Raised for malformed CSV input.
    class Error < Exception
    end

    # Reads CSV records from a string.
    class Reader
      property comma : Char = ','
      property? lazy_quotes : Bool = false

      # Number of fields each record must have: 0 takes the first record's count, negative allows any.
      property fields_per_record : Int32 = 0

      @pos = 0

      def initialize(input : String)
        @text = input.lchop('\uFEFF').gsub("\r\n", "\n").chars
      end

      # Returns the next record, or nil at the end of input.
      def read : Array(String)?
        record = read_record || return nil
        if @fields_per_record > 0
          raise Error.new("wrong number of fields") if record.size != @fields_per_record
        elsif @fields_per_record == 0
          @fields_per_record = record.size
        end
        record
      end

      # Returns every remaining record.
      def read_all : Array(Array(String))
        records = [] of Array(String)
        while record = read
          records << record
        end
        records
      end

      private def read_record : Array(String)?
        text = @text
        while @pos < text.size && text[@pos] == '\n'
          @pos += 1
        end
        return nil if @pos >= text.size

        fields = [] of String
        loop do
          if text[@pos]? == '"'
            @pos += 1
            field = String::Builder.new
            loop do
              raise Error.new("extraneous or missing \" in quoted-field") if @pos >= text.size && !@lazy_quotes
              if @pos >= text.size
                fields << field.to_s
                return fields
              end
              c = text[@pos]
              if c == '"'
                nxt = text[@pos + 1]?
                if nxt == '"'
                  field << '"'
                  @pos += 2
                elsif nxt == @comma
                  @pos += 2
                  fields << field.to_s
                  break
                elsif nxt == '\n' || nxt.nil?
                  @pos += nxt ? 2 : 1
                  fields << field.to_s
                  return fields
                elsif @lazy_quotes
                  field << '"'
                  @pos += 1
                else
                  raise Error.new("extraneous or missing \" in quoted-field")
                end
              else
                field << c
                @pos += 1
              end
            end
          else
            start = @pos
            while @pos < text.size && text[@pos] != @comma && text[@pos] != '\n'
              raise Error.new("bare \" in non-quoted-field") if text[@pos] == '"' && !@lazy_quotes
              @pos += 1
            end
            fields << text[start...@pos].join
            if @pos < text.size && text[@pos] == @comma
              @pos += 1
              next
            end
            @pos += 1 if @pos < text.size
            return fields
          end
        end
      end
    end

    # Returns *record* as one CSV line, quoting fields the way Go's writer does.
    def self.line(record : Array(String), comma : Char = ',') : String
      String.build do |io|
        record.each_with_index do |field, i|
          io << comma if i > 0
          if needs_quotes?(field, comma)
            io << '"'
            field.each_char do |c|
              io << (c == '"' ? %("") : c)
            end
            io << '"'
          else
            io << field
          end
        end
        io << '\n'
      end
    end

    private def self.needs_quotes?(field : String, comma : Char) : Bool
      return false if field.empty?
      return true if field == "\\."
      return true if field.includes?(comma) || field.includes?('"') || field.includes?('\r') || field.includes?('\n')
      field[0].whitespace?
    end
  end
end
