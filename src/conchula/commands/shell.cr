require "file_utils"
require "./shell/syntax"
require "./shell/history"
require "./shell/scrollback"
require "./shell/block"
require "./shell/job"
require "./shell/dialect"
require "./shell/interpreter"
require "./shell/completion"
require "./shell/prompt"
require "./shell/model"
require "./shell/splits"

module Conchula::Commands
  # `conchula shell`: runs commands typed on a prompt and shows each with its output as a block in a pager above it.
  module Shell
    def self.run(v : CLI::Values) : Nil
      model = Model.new(shell: v.string("shell").presence || Conchula.context.shell,
        prompt: v.string("prompt"), prompt_style: v.style("prompt."), placeholder: v.string("placeholder"),
        command_style: v.style("command."), status_style: v.style("status."),
        history_path: history_path(v.string("history")), scrollback: v.int("scrollback"),
        match_style: v.style("match."), match_highlight_style: v.style("match-highlight."),
        max_lines: v.int("max-lines"), block_height: v.int("block-height"),
        fold: FoldPolicy.parse(v.string("fold")), border: Border::NAMED[v.string("border")],
        border_style: v.style("border."))
      splits = Splits.new(model)
      begin
        TUI::Program.new(splits, alt_screen: true, mouse: true, drag: true, hover: true).run
      ensure
        splits.close
      end
    end

    # Returns how a command that ended with *status* failed, as its block shows it, or nil when it succeeded.
    def self.note(status : Process::Status) : String?
      if status.signal_exit?
        status.exit_signal?.try(&.to_s.downcase) || "signal"
      elsif (code = status.exit_code?) && code != 0
        "exit #{code}"
      end
    end

    # Returns the exit code of *status* as shells count it: 128 and the signal's number after a signal.
    def self.code(status : Process::Status) : Int32
      return 128 + (status.exit_signal?.try(&.value) || 0) if status.signal_exit?
      status.exit_code? || 1
    end

    # Returns *dir* with the home directory as `~`.
    def self.place(dir : String) : String
      home = Path.home.to_s
      return dir unless home.size > 1 && (dir == home || dir.starts_with?("#{home}/"))
      "~#{dir[home.size..]}"
    end

    # Returns *span* as a short time: `12ms`, `1.2s` or `1m05s`.
    def self.duration(span : Time::Span) : String
      ms = span.total_milliseconds
      return "#{ms.round.to_i}ms" if ms < 1000
      return "#{(ms / 1000).round(1)}s" if ms < 60_000
      seconds = span.total_seconds.to_i
      "#{seconds // 60}m#{(seconds % 60).to_s.rjust(2, '0')}s"
    end
  end
end
