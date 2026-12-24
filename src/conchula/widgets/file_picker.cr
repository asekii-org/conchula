module Conchula::Widgets
  # Browses directories and picks a file or directory.
  class FilePicker
    MARGIN_BOTTOM = 5

    GO_TO_TOP  = Binding.new(%w(g), "g", "first")
    GO_TO_LAST = Binding.new(%w(G), "G", "last")
    DOWN       = Binding.new(%w(j down ctrl+n), "j", "down")
    UP         = Binding.new(%w(k up ctrl+p), "k", "up")
    PAGE_UP    = Binding.new(%w(K pgup), "pgup", "page up")
    PAGE_DOWN  = Binding.new(%w(J pgdown), "pgdown", "page down")
    BACK       = Binding.new(%w(h backspace left esc), "h", "back")
    OPEN       = Binding.new(%w(l right enter shift+enter), "l", "open")
    SELECT     = Binding.new(%w(enter shift+enter), "enter", "select")

    # Styles of the listing.
    record Styles,
      disabled_cursor : Style = Style.new.foreground("247"),
      cursor : Style = Style.new.foreground("212"),
      symlink : Style = Style.new.foreground("36"),
      directory : Style = Style.new.foreground("99"),
      file : Style = Style.new,
      disabled_file : Style = Style.new.foreground("243"),
      permission : Style = Style.new.foreground("244"),
      selected : Style = Style.new.foreground("212").bold,
      disabled_selected : Style = Style.new.foreground("247"),
      file_size : Style = Style.new.foreground("240").width(7).align(Pos::RIGHT),
      empty_directory : Style = Style.new.foreground("240").padding_left(2)

    # A directory entry with its unfollowed file info.
    record Entry, name : String, info : File::Info do
      def dir? : Bool
        info.directory?
      end

      def symlink? : Bool
        info.symlink?
      end
    end

    # The listing of a directory, tagged with the picker that asked for it.
    class ReadDirMsg < TUI::Msg
      getter id : UInt64
      getter entries : Array(Entry)

      def initialize(@id : UInt64, @entries : Array(Entry))
      end
    end

    @@next_id = 0_u64

    property path : String
    property current_directory : String
    property allowed_types = [] of String
    property? show_permissions = true
    property? show_size = true
    property? show_hidden = false
    property? dir_allowed = false
    property? file_allowed = true
    property? auto_height = true
    property cursor : String = ">"
    property styles : Styles = Styles.new
    getter height : Int32 = 1

    # Returns the path chosen by the last message, or nil if it chose none.
    getter selected_path : String? = nil

    @files = [] of Entry
    @selected = 0
    @min_idx = 0
    @stack = [] of {Int32, Int32}
    @clicks = TUI::ClickTracker.new
    @id : UInt64

    def initialize(@current_directory : String = ".")
      @path = @current_directory
      @@next_id += 1
      @id = @@next_id
    end

    # Sets the number of rows to draw, at least 1.
    def height=(h : Int32) : Nil
      @height = Math.max(1, h)
      show_selected
    end

    def init : TUI::Cmd?
      read_dir(@current_directory)
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      @selected_path = nil
      case msg
      when ReadDirMsg
        return nil unless msg.id == @id
        @files = msg.entries
        select_entry(@selected)
      when TUI::ResizeMsg
        self.height = msg.height - MARGIN_BOTTOM if @auto_height
      when TUI::MouseMsg
        return mouse(msg)
      when TUI::KeyMsg
        return handle_key(msg)
      end
      nil
    end

    def view : String
      if @files.empty?
        return @styles.empty_directory.height(@height).max_height(@height).render("Bummer. No Files Found.")
      end
      s = String.build do |io|
        @min_idx.upto(Math.min(@min_idx + @height, @files.size) - 1) do |i|
          entry = @files[i]
          size = FilePicker.human_bytes(entry.info.size.to_u64)
          name = printable(entry.name)
          target = entry.symlink? ? printable(resolve(entry.name) || "") : ""
          disabled = !allowed?(entry.name) && !entry.dir?
          if i == @selected
            line = String.build do |sel|
              sel << ' ' << FilePicker.mode_string(entry.info) if @show_permissions
              sel << size.rjust(@styles.file_size.width || 0) if @show_size
              sel << ' ' << name
              sel << " → " << target if entry.symlink?
            end
            if disabled
              io << @styles.disabled_cursor.render(@cursor) << @styles.disabled_selected.render(line)
            else
              io << @styles.cursor.render(@cursor) << @styles.selected.render(line)
            end
            io << '\n'
            next
          end
          style = if entry.dir?
                    @styles.directory
                  elsif entry.symlink?
                    @styles.symlink
                  elsif disabled
                    @styles.disabled_file
                  else
                    @styles.file
                  end
          file_name = style.render(name)
          io << @styles.cursor.render(" ")
          file_name += " → " + target if entry.symlink?
          io << ' ' << @styles.permission.render(FilePicker.mode_string(entry.info)) if @show_permissions
          io << @styles.file_size.render(size) if @show_size
          io << ' ' << file_name << '\n'
        end
      end
      # Exactly *height* lines: one more and an inline frame would push the first row off a full window.
      s = s.chomp
      s + "\n" * Math.max(0, @height - (s.count('\n') + 1))
    end

    def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
      return Tesserula::PointerShape::Default unless index = entry_at(y)
      entry = @files[index]
      allowed?(entry.name) || entry.dir? || entry.symlink? ? Tesserula::PointerShape::Pointer : Tesserula::PointerShape::Default
    end

    private def entry_at(y : Int32) : Int32?
      @min_idx + y if 0 <= y < Math.min(@height, @files.size - @min_idx)
    end

    # Fits the window of shown entries to the height and the listing, keeping the selected entry in it.
    # The only place that bounds `@min_idx`: key handlers move it freely and then come through here.
    private def show_selected : Nil
      @min_idx = @min_idx.clamp(0, Math.max(0, @files.size - @height))
      @min_idx = @min_idx.clamp(Math.max(0, @selected - @height + 1), @selected)
    end

    # Selects the entry at *index*, or the nearest one there is, and shows it.
    private def select_entry(index : Int32) : Nil
      @selected = index.clamp(0, Math.max(0, @files.size - 1))
      show_selected
    end

    # Returns *text* with control characters replaced, so that a file name cannot send escape sequences
    # to the terminal or break the line. Not `Char#control?`: that also matches the joiners in emoji and
    # the private-use glyphs of icon fonts.
    private def printable(text : String) : String
      text.scrub.gsub { |c| c.ord < 0x20 || 0x7f <= c.ord <= 0x9f ? '?' : c }
    end

    private def handle_key(msg : TUI::KeyMsg) : TUI::Cmd?
      case msg
      when GO_TO_TOP
        select_entry(0)
      when GO_TO_LAST
        select_entry(@files.size - 1)
      when DOWN
        select_entry(@selected + 1)
      when UP
        select_entry(@selected - 1)
      when PAGE_DOWN
        @min_idx += @height
        select_entry(@selected + @height)
      when PAGE_UP
        @min_idx -= @height
        select_entry(@selected - @height)
      when BACK
        @current_directory = File.dirname(@current_directory)
        # Bounded once the listing arrives: @files still holds the directory being left.
        @selected, @min_idx = @stack.pop? || {0, 0}
        return read_dir(@current_directory)
      when OPEN
        return open(SELECT.matches?(msg))
      end
      nil
    end

    private def mouse(msg : TUI::MouseMsg) : TUI::Cmd?
      index = @min_idx + msg.y if 0 <= msg.y < Math.min(@height, @files.size - @min_idx)
      clicked = @clicks.click?(msg, index)
      case msg.button
      when .wheel_up?   then select_entry(@selected - 1)
      when .wheel_down? then select_entry(@selected + 1)
      end
      return nil unless clicked && index
      select_entry(index)
      open(true)
    end

    # Enters the selected entry if it is a directory; with *choose*, also chooses it if it is allowed.
    private def open(choose : Bool) : TUI::Cmd?
      entry = @files[@selected]? || return nil
      dir = entry.dir?
      if entry.symlink?
        info = resolve(entry.name).try { |t| File.info?(t) } || return nil
        dir = true if info.directory?
      end
      if choose && (dir ? @dir_allowed : @file_allowed)
        @path = File.join(@current_directory, entry.name)
        @selected_path = @path if allowed?(@path)
      end
      return nil unless dir
      @current_directory = File.join(@current_directory, entry.name)
      @stack << {@selected, @min_idx}
      @selected = 0
      @min_idx = 0
      read_dir(@current_directory)
    end

    private def resolve(name : String) : String?
      File.realpath(File.join(@current_directory, name))
    rescue File::Error
      nil
    end

    private def allowed?(file : String) : Bool
      @allowed_types.empty? || @allowed_types.any? { |ext| file.ends_with?(ext) }
    end

    private def read_dir(dir : String) : TUI::Cmd
      id, hidden = @id, @show_hidden
      -> {
        names = begin
          Dir.children(dir)
        rescue File::Error
          return nil
        end
        entries = names.compact_map do |name|
          next if !hidden && name.starts_with?('.')
          info = File.info?(File.join(dir, name), follow_symlinks: false) || next
          Entry.new(name, info)
        end
        entries.sort! do |a, b|
          a.dir? == b.dir? ? a.name.to_slice <=> b.name.to_slice : (a.dir? ? -1 : 1)
        end
        ReadDirMsg.new(id, entries).as(TUI::Msg?)
      }
    end

    # Returns *bytes* in SI units without a space, as in `4.1kB`.
    def self.human_bytes(bytes : UInt64) : String
      return "#{bytes}B" if bytes < 10
      units = %w(B kB MB GB TB PB EB)
      e = (Math.log(bytes.to_f) / Math.log(1000.0)).floor.to_i
      value = ((bytes.to_f / 1000.0 ** e) * 10 + 0.5).floor / 10
      value < 10 ? "#{"%.1f" % value}#{units[e]}" : "#{value.round.to_i64}#{units[e]}"
    end

    # Returns the permission string of *info* the way Go formats a `FileMode`, as in `drwxr-xr-x`.
    def self.mode_string(info : File::Info) : String
      String.build do |io|
        flags = info.flags
        type = info.type
        io << 'd' if type.directory?
        io << 'L' if type.symlink?
        io << 'D' if type.block_device? || type.character_device?
        io << 'p' if type.pipe?
        io << 'S' if type.socket?
        io << 'u' if flags.set_user?
        io << 'g' if flags.set_group?
        io << 'c' if type.character_device?
        io << 't' if flags.sticky?
        io << '?' if type.unknown?
        io << '-' if io.bytesize == 0
        perm = info.permissions.value
        "rwxrwxrwx".each_char_with_index do |c, i|
          io << (perm & (1 << (8 - i)) != 0 ? c : '-')
        end
      end
    end
  end
end
