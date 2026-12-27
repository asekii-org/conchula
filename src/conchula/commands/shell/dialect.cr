module Conchula
  module Commands
    module Shell
      # How one family of shells is run and how its lines read.
      #
      # :nodoc:
      record Dialect,
        grammar : Grammar,
        # Runs a line and saves the state it leaves; nil runs lines with a plain `-c`.
        script : String? = nil,
        # Flags for a line, which must not read the startup files again.
        flags : Array(String) = [] of String,
        # Whether the argument after `-c SCRIPT` is `$0`.
        named : Bool = true,
        # Whether *script* can save what the startup files define.
        snapshot : Bool = false do
        # Returns the dialect of the shell at *program*, by its file name.
        def self.of(program : String) : Dialect
          TABLE[File.basename(program)]? || OTHER
        end

        # Whether the state a line leaves carries over to the next line.
        def stateful? : Bool
          !@script.nil?
        end

        # Returns the command that runs *line* on the state in *prior* and saves to *state*.
        def line(program : String, home : String, prior : String, state : String, line : String) : Array(String)
          return [program, "-c", line] unless script = @script
          command(program, @flags, script) << home << prior << state << line
        end

        # Returns the command that runs the startup files and saves to *state*.
        def startup(program : String, home : String, state : String) : Array(String)?
          return unless @snapshot && (script = @script)
          command(program, ["-i"], script) << home << "" << state
        end

        private def command(program : String, flags : Array(String), script : String) : Array(String)
          argv = [program].concat(flags) << "-c" << script
          argv << program if @named
          argv
        end

        POSIX = new(Grammar::POSIX, {{ read_file("#{__DIR__}/../../../../share/dialects/sh.sh") }})
        OTHER = new(Grammar::POSIX)
        TABLE = {
          "sh"   => POSIX,
          "dash" => POSIX,
          "ash"  => POSIX,
          "ksh"  => POSIX,
          "mksh" => POSIX,
          "bash" => new(Grammar::POSIX, {{ read_file("#{__DIR__}/../../../../share/dialects/bash.bash") }}, snapshot: true),
          "zsh"  => new(Grammar::POSIX, {{ read_file("#{__DIR__}/../../../../share/dialects/zsh.zsh") }}, ["-f"], snapshot: true),
          "fish" => new(Grammar::FISH, {{ read_file("#{__DIR__}/../../../../share/dialects/fish.fish") }}, ["--no-config"], named: false, snapshot: true),
        }
      end
    end
  end
end
