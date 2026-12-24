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

      cell = Style.new.padding(0, 1).inherit(v.style("cell."))
      header = Style.new.bold.padding(0, 1).inherit(v.style("header."))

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
        table.style_func = ->(row : Int32, _col : Int32) { row == 0 ? header : cell }
        Conchula.puts(table.render)
        return
      end

      padding = CLI.spacing(v.string("padding"))
      height = v.int("height")
      model = Widgets::TablePicker.new(
        data.columns, widths(data, v.ints("widths")), data.rows,
        header: header, cell: cell, selected_style: v.style("selected."),
        height: height > 0 ? height - padding[0] - padding[2] : nil,
        show_help: v.bool("show-help"), hide_count: v.bool("hide-count"),
        padding: padding,
      )
      TUI::Program.new(model, timeout: v.duration("timeout"), mouse: v.bool("mouse")).run
      row = model.selected || [] of String
      col = v.int("return-column")
      row = [row[col - 1]] if col > 0 && col <= row.size
      Conchula.stdout.print(GoCSV.line(row, comma))
      Conchula.stdout.flush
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
                 raise Error.new("could not render file: open #{file}: #{ex.os_error.try(&.message.try(&.downcase)) || ex.message}")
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

      rows.each do |row|
        raise Error.new("invalid number of columns") if row.size > columns.size
        row.concat(Array.new(columns.size - row.size, "")) if row.size < columns.size
      end
      Data.new(columns, rows)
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
