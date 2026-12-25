module Conchula
  CLI.declare Table, "Render a table of data",
    cli_only: %w[separator file lazy-quotes fields-per-record return-column print border border.] do
    key_map
    flag "separator", :string, "Row separator", short: 's', default: ","
    flag "columns", :strings, "Column names", short: 'c'
    flag "widths", :ints, "Column widths", short: 'w'
    flag "height", :int, "Table height", default: "0"
    flag "print", :bool, "static print", short: 'p', default: "false"
    flag "file", :string, "file path", short: 'f', default: ""
    flag "border", :string, "border style", short: 'b', default: "rounded", choices: %w(rounded thick normal hidden double none inner)
    flag "show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: true
    flag "hide-count", :bool, "Hide item count on help keybinds", default: "false", negatable: true, env: true
    flag "lazy-quotes", :bool, "If LazyQuotes is true, a quote may appear in an unquoted field and a non-doubled quote may appear in a quoted field", default: "false", env: true
    flag "fields-per-record", :int, "Sets the number of expected fields per record", default: "0", env: true
    styles "border."
    styles "cell."
    styles "header."
    styles "selected.", {"foreground" => "212"}
    flag "return-column", :int, "Which column number should be returned instead of whole row as string. Default=0 returns whole Row", short: 'r', default: "0"
    flag "timeout", :duration, "Timeout until table returns selected row", default: "0s", env: true
    flag "mouse", :bool, "Pick a row with a click and scroll with the wheel", default: "false", env: true
    padding

    # Returns the row the user picks, or nil when they leave with esc or there are no rows. Without *columns* the first
    # row holds the column names. Short rows are filled with empty cells.
    #
    # Raises `Aborted` on ctrl+c, `TimedOut` after *timeout*, and `Error` when a row has more cells than there are
    # columns, there are no columns, or there is no terminal.
    #
    # ```
    # row = Conchula.table([["web", "up"], ["db", "down"]], columns: %w[Service State])
    # ```
    def table(rows : Enumerable(Enumerable(String))) : Array(String)?
      Commands::Table.pick(rows.map(&.to_a).to_a, settings)
    end
  end
end

module Conchula::Commands
  # `conchula table`: renders CSV data as a table, or lets the user pick a row.
  module Table
    # Borders that draw only the lines between cells, with no frame around the table, by name.
    INNER = {"inner" => Border::NORMAL}

    # Parsed table input: column titles and padded rows.
    record Data, columns : Array(String), rows : Array(Array(String))

    def self.run(v : CLI::Values) : Nil
      separator = v.string("separator")
      raise Error.new("separator must be single character") unless separator.size == 1
      comma = separator[0]
      data = load(v, comma)

      settings = Settings.new(v)

      if v.bool("print")
        table = Conchula::Table.new(data.columns, data.rows)
        table.border_style = v.style("border.")
        name = v.string("border")
        if inner = INNER[name]?
          table.border = inner
          table.border_top = table.border_bottom = table.border_left = table.border_right = false
        else
          table.border = Border::NAMED[name]? || Border::NONE
        end
        cell, header = cell_style(settings), header_style(settings)
        table.style_func = ->(row : Int32, _col : Int32) { row == 0 ? header : cell }
        Conchula.puts(table.render)
        return
      end

      row = pick(data, settings) || [] of String
      col = v.int("return-column")
      row = [row[col - 1]] if col > 0 && col <= row.size
      Conchula.stdout.print(GoCSV.line(row, comma))
      Conchula.stdout.flush
    end

    # Returns the picked row, or nil when the user left with esc or there is
    # none. The first of *rows* holds the column names unless *settings* does.
    def self.pick(rows : Array(Array(String)), settings : Settings) : Array(String)?
      columns = settings.columns
      if columns.empty?
        columns = rows.first? || [] of String
        rows = rows.skip(1)
      end
      raise Error.new("no columns") if columns.empty?
      pick(fill(columns, rows), settings)
    end

    # :ditto:
    def self.pick(data : Data, settings : Settings) : Array(String)?
      padding = settings.padding
      height = settings.height
      model = Widgets::TablePicker.new(
        data.columns, widths(data, settings.widths), data.rows,
        header: header_style(settings), cell: cell_style(settings), selected_style: settings.selected_style,
        height: height > 0 ? height - padding[0] - padding[2] : nil,
        show_help: settings.show_help?, hide_count: settings.hide_count?,
        padding: padding,
      )
      TUI::Program.new(model, timeout: settings.timeout, mouse: settings.mouse?, hover: true).run
      model.selected
    end

    private def self.cell_style(settings : Settings) : Style
      Style.new.padding(0, 1).inherit(settings.cell_style)
    end

    private def self.header_style(settings : Settings) : Style
      Style.new.bold.padding(0, 1).inherit(settings.header_style)
    end

    # Pads short rows with empty cells, leaving the given rows as they are.
    private def self.fill(columns : Array(String), rows : Array(Array(String))) : Data
      filled = rows.map do |row|
        raise Error.new("invalid number of columns") if row.size > columns.size
        row.size < columns.size ? row + Array.new(columns.size - row.size, "") : row
      end
      Data.new(columns, filled)
    end

    private def self.load(v : CLI::Values, comma : Char) : Data
      file = v.string("file")
      text = if file.empty?
               raise Error.new("no data provided") if Stdin.empty?
               Conchula.stdin.gets_to_end
             else
               begin
                 File.read(Conchula.context.path(file))
               rescue ex : File::Error
                 raise Error.new("could not render file: open #{file}: #{Conchula.reason(ex)}")
               end
             end

      reader = GoCSV::Reader.new(text)
      reader.comma = comma
      reader.lazy_quotes = v.bool("lazy-quotes")
      reader.fields_per_record = v.int("fields-per-record")

      columns = v.strings("columns")
      if columns.empty?
        columns = begin
          reader.read
        rescue GoCSV::Error
          nil
        end || raise Error.new("unable to parse columns")
      end
      rows = begin
        reader.read_all
      rescue GoCSV::Error
        raise Error.new("invalid data provided")
      end

      fill(columns, rows)
    end

    # Column widths for the picker: the *given* ones, or else the widest cell.
    private def self.widths(data : Data, given : Array(Int32)) : Array(Int32)
      widths = data.columns.map_with_index { |title, i| given[i]? || Ansi.max_line_width(title) }
      return widths unless given.empty?
      data.rows.each do |row|
        row.each_with_index { |cell, i| widths[i] = Math.max(widths[i], Ansi.max_line_width(cell)) }
      end
      widths
    end
  end
end
