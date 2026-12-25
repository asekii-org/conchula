module Conchula
  module Commands
    module Shell
      # What the tab key adds to a line: *insert* goes in at the cursor,
      # *candidates* are the names that fit what is typed.
      #
      # :nodoc:
      record Completion, insert : String = "", candidates : Array(String) = [] of String

      # :nodoc:
      struct Completion
        # Commands whose arguments are directories.
        DIRECTORY_COMMANDS = %w(cd pushd rmdir)
        # Commands that run the command after them.
        PREFIXES = %w(sudo doas env command exec nohup time nice)
        # Characters that need no quoting in a word.
        PLAIN = "_-./,:+@%="

        # A name that fits; directories get a slash instead of a space.
        private record Match, name : String, directory : Bool = false do
          def label : String
            @directory ? "#{@name}/" : @name
          end
        end

        # Returns the completion of *text*, the line up to the cursor. *following*
        # is the character after the cursor, *words* the commands the shell defines.
        def self.of(text : String, following : Char? = nil, *, dir : String, vars : Hash(String, String),
                    words : Array(String) = [] of String, grammar : Grammar = Grammar::POSIX) : Completion
          reader = Reader.new(text, vars, grammar)
          return new if reader.idle?
          frame = reader.frame
          if name = reader.variable
            return variables(name, reader.braced?, vars, dir)
          end
          return new if frame.opaque?
          return new("/", ["~/"]) if frame.tilde?

          fragment = frame.word[frame.fragment..].join
          runs = frame.command? && !frame.redirect? && frame.fragment == 0
          slash = fragment.rindex('/')
          if runs && slash.nil?
            return new if fragment.empty?
            typed = fragment
            matches = commands(typed, vars, words)
            matches = paths(dir, typed, &.directory) if matches.empty?
          else
            typed = slash ? fragment[slash + 1..] : fragment
            base = slash ? File.expand_path(fragment[0..slash], dir) : dir
            return new("/", ["../"]) if typed == ".."
            only_directories = !frame.redirect? && frame.name.in?(DIRECTORY_COMMANDS)
            matches = paths(base, typed) do |match|
              match.directory || (runs ? File::Info.executable?(File.join(base, match.name)) : !only_directories)
            end
          end
          build(matches, typed, frame.quote, following, grammar)
        end

        private def self.build(matches : Array(Match), typed : String, quote : Char?, following : Char?, grammar : Grammar) : Completion
          return new if matches.empty?
          matches.uniq!(&.name).sort_by!(&.name)
          insert = escape(common(matches)[typed.size..], quote, grammar)
          if matches.size == 1
            if matches.first.directory
              insert += "/" unless following == '/'
            elsif following.nil? || following.whitespace?
              insert += quote.to_s
              insert += " " if following.nil?
            end
          end
          new(insert, matches.map(&.label))
        end

        private def self.variables(typed : String, braced : Bool, vars : Hash(String, String), dir : String) : Completion
          names = vars.keys.select(&.starts_with?(typed)).sort!
          return new if names.empty?
          insert = common(names.map { |name| Match.new(name) })[typed.size..]
          if names.size == 1
            insert += "}" if braced
            value = vars[names.first]
            insert += "/" if value.starts_with?('/') && value != "/" && Dir.exists?(value)
          end
          new(insert, names)
        end

        private def self.commands(typed : String, vars : Hash(String, String), words : Array(String)) : Array(Match)
          matches = words.select { |word| fits?(word, typed) }.map { |word| Match.new(word) }
          vars["PATH"]?.try &.split(':', remove_empty: true).uniq!.each do |path|
            each_name(path, typed) do |name|
              file = File.join(path, name)
              matches << Match.new(name) if File::Info.executable?(file) && !Dir.exists?(file)
            end
          end
          matches
        end

        private def self.paths(base : String, typed : String, & : Match -> Bool) : Array(Match)
          matches = [] of Match
          each_name(base, typed) do |name|
            match = Match.new(name, Dir.exists?(File.join(base, name)))
            matches << match if yield match
          end
          matches
        end

        private def self.each_name(path : String, typed : String, & : String ->) : Nil
          Dir.each_child(path) { |name| yield name if fits?(name, typed) }
        rescue File::Error
          # Not a directory, or not ours to read.
        end

        # Hidden files and private functions show once their first character is typed.
        private def self.fits?(name : String, typed : String) : Bool
          return false unless name.starts_with?(typed) && name.valid_encoding?
          return false if typed.empty? && name.starts_with?('.')
          return false if typed.empty? && name.starts_with?("__")
          name.each_char.none?(&.control?)
        end

        private def self.common(matches : Array(Match)) : String
          first = matches.first.name.chars
          size = matches.min_of do |match|
            count = 0
            match.name.each_char do |char|
              break unless first[count]? == char
              count += 1
            end
            count
          end
          first[0, size].join
        end

        private def self.escape(text : String, quote : Char?, grammar : Grammar) : String
          String.build do |io|
            text.each_char do |char|
              case quote
              when '"'
                io << '\\' if char.in?('"', '\\', '$') || (char == '`' && grammar.backticks)
                io << char
              when '\''
                if grammar.raw_quotes
                  io << (char == '\'' ? "'\\''" : char)
                else
                  io << '\\' if char.in?('\'', '\\')
                  io << char
                end
              else
                io << '\\' unless char.alphanumeric? || !char.ascii? || PLAIN.includes?(char)
                io << char
              end
            end
          end
        end

        # The word being typed and the command it belongs to.
        private class Frame
          getter closer : Char?
          property quote : Char? = nil
          getter word = [] of Char
          # Name of the command, once its word is complete.
          property name : String? = nil
          # Index in `word` where the path starts, after `NAME=` or `--option=`.
          property fragment = 0
          property? command = true
          property? prefixed = false
          property? redirect = false
          property? started = false
          # Whether the word holds text only the shell knows.
          property? opaque = false
          # Whether the word is a lone `~`.
          property? tilde = false

          def initialize(@closer : Char? = nil)
          end

          def add(char : Char) : Nil
            @started = true
            @word << char
          end

          def add(text : String) : Nil
            @started = true
            text.each_char { |char| @word << char }
          end

          def end_word(grammar : Grammar) : Nil
            return unless started?
            if redirect?
              self.redirect = false
            elsif command?
              word = @word.join
              if PREFIXES.includes?(word)
                self.prefixed = true
              elsif !leads?(word, grammar)
                self.name = word
                self.command = false
              end
            end
            clear_word
          end

          def clear_word : Nil
            @word.clear
            self.started = self.opaque = self.tilde = false
            self.fragment = 0
          end

          def end_command(grammar : Grammar) : Nil
            end_word(grammar)
            self.command = true
            self.prefixed = self.redirect = false
            self.name = nil
          end

          # Whether a command may still follow *word*.
          private def leads?(word : String, grammar : Grammar) : Bool
            return true if @fragment > 0 && !word.starts_with?('-')
            return true if prefixed? && word.starts_with?('-')
            grammar.leaders.includes?(word) || (grammar.keywords[word]? || 0) > 0
          end
        end

        # Reads a line up to the cursor.
        private class Reader
          getter frame = Frame.new
          # Name of the variable the text ends in.
          getter variable : String? = nil
          getter? braced = false
          # Whether the text ends in a comment or a lone backslash.
          getter? idle = false

          def initialize(text : String, @vars : Hash(String, String), @grammar : Grammar)
            @chars = text.chars
            @frames = [] of Frame
            index = 0
            while index < @chars.size
              index = read(index)
            end
          end

          # Reads the character at *index*; returns the index to go on from.
          private def read(index : Int32) : Int32
            char = @chars[index]
            following = @chars[index + 1]?
            case @frame.quote
            when '\''
              if char == '\''
                @frame.quote = nil
              elsif char == '\\' && !@grammar.raw_quotes && following.in?('\'', '\\')
                return take(following, index)
              else
                @frame.add(char)
              end
            when '"'
              case char
              when '"' then @frame.quote = nil
              when '$' then return dollar(index)
              when '\\'
                return take(following, index) if following.in?('"', '\\', '$', '`')
                @frame.add(char)
              else
                @grammar.backticks && char == '`' ? backtick : @frame.add(char)
              end
            else
              return bare(char, following, index)
            end
            index + 1
          end

          private def take(char : Char?, index : Int32) : Int32
            char.try { |c| @frame.add(c) }
            index + 2
          end

          private def bare(char : Char, following : Char?, index : Int32) : Int32
            case char
            when '\'', '"'
              @frame.quote = char
              @frame.started = true
            when '\\'
              return index + 2 if following == '\n'
              @idle = following.nil?
              return take(following, index)
            when '$'       then return dollar(index)
            when '('       then open(')')
            when ')'       then close(')')
            when ' ', '\t' then @frame.end_word(@grammar)
            when '\n', ';', '|'
              @frame.end_command(@grammar)
            when '&'
              @frame.end_command(@grammar) unless index > 0 && @chars[index - 1] == '>'
            when '<', '>'
              # A number right before is a file descriptor, not a word.
              @frame.word.all?(&.ascii_number?) ? @frame.clear_word : @frame.end_word(@grammar)
              @frame.redirect = true
            when '#'
              return comment(index) unless @frame.started?
              @frame.add(char)
            when '~' then tilde(following)
            when '=' then equals
            when '`' then @grammar.backticks ? backtick : @frame.add(char)
            else          @frame.add(char)
            end
            index + 1
          end

          private def comment(index : Int32) : Int32
            stop = @chars.index('\n', index)
            @idle = stop.nil?
            stop || @chars.size
          end

          private def equals : Nil
            word = @frame.word
            starts = @frame.fragment == 0 && (word.first? == '-' || name?(word))
            @frame.add('=')
            @frame.fragment = word.size if starts
          end

          private def name?(word : Array(Char)) : Bool
            return false if word.empty? || word.first.ascii_number?
            word.all? { |char| name_char?(char) }
          end

          private def name_char?(char : Char) : Bool
            char.ascii_alphanumeric? || char == '_'
          end

          private def tilde(following : Char?) : Nil
            home = @vars["HOME"]?
            if home.nil? || @frame.word.size != @frame.fragment
              @frame.add('~')
            elsif following == '/'
              @frame.add(home)
            else
              @frame.add('~')
              @frame.tilde = following.nil?
            end
          end

          private def dollar(index : Int32) : Int32
            start = index + 1
            if @chars[start]? == '('
              open(')')
              return start + 1
            end
            braced = @chars[start]? == '{'
            start += 1 if braced
            stop = start
            while (char = @chars[stop]?) && name_char?(char)
              stop += 1
            end
            name = @chars[start...stop].join
            if stop == @chars.size
              @variable = name
              @braced = braced
              @frame.started = true
              return stop
            end
            if braced
              # Anything but a plain name is the shell's to work out.
              plain = @chars[stop]? == '}'
              stop = (@chars.index('}', stop) || @chars.size - 1) + 1
              name = "" unless plain
            elsif name.empty?
              @frame.add('$')
              return start
            end
            value = @vars[name]?
            value ? @frame.add(value) : unknown
            stop
          end

          private def unknown : Nil
            @frame.started = true
            @frame.opaque = true
          end

          private def backtick : Nil
            @frame.closer == '`' ? close('`') : open('`')
          end

          private def open(closer : Char) : Nil
            @frames << @frame
            @frame = Frame.new(closer)
          end

          private def close(closer : Char) : Nil
            return unless @frame.closer == closer
            @frame = @frames.pop
            unknown
          end
        end
      end
    end
  end
end
