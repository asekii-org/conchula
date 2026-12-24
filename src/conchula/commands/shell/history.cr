module Conchula::Commands::Shell
  # Returns the history file *path* names: the default under `$XDG_STATE_HOME` when empty, none for `-`.
  # The default is the history under the legacy name when only that exists.
  def self.history_path(path : String) : String?
    return nil if path == "-"
    return path unless path.empty?
    state = Conchula.context["XDG_STATE_HOME"]?.presence || Path.home.join(".local", "state").to_s
    path = File.join(state, "conchula", "shell_history")
    gum = File.join(state, "gum", "shell_history")
    !File.exists?(path) && File.exists?(gum) ? gum : path
  end

  # Returns *entry* as history file lines: each line but the last ends in `\`.
  def self.history_entry(entry : String) : String
    entry.split('\n').join("\\\n")
  end

  # Returns the entries the lines of a history file hold, a line ending in `\` going on with the next.
  def self.history_entries(lines : Array(String)) : Array(String)
    entries = [] of String
    current = [] of String
    lines.each do |line|
      if line.ends_with?('\\')
        current << line[0...-1]
      else
        current << line
        entry = current.join('\n')
        entries << entry unless entry.empty?
        current.clear
      end
    end
    entries << current.join('\n') unless current.empty?
    entries
  end
end
