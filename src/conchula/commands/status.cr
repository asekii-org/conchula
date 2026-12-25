module Conchula
  CLI.declare StatusCommand, "Print the directory, branch, exit code and duration for a prompt", cli_only: %w[shell], command: "status" do
    flag("directory", :string, "Directory to show instead of the current one", default: "")
    flag("exit-code", :int, "Exit code of the last command, shown unless it is 0", default: "0")
    flag("duration", :duration, "How long the last command took", default: "0s")
    flag("min-duration", :duration, "Shortest duration to show", default: "1s", env: true)
    flag("width", :int, "Width to fill, 0 for as short as possible", default: "0", env: true)
    flag("shell", :string, "Shell whose prompt shows the line", default: "none", env: true,
      choices: %w(none zsh bash fish))
    styles("directory.", {"foreground" => "6"})
    styles("branch.", {"foreground" => "5"})
    styles("exit-code.", {"foreground" => "1"})
    styles("duration.", {"foreground" => "241"})

    # Returns a prompt line with the directory, git branch, exit code and
    # duration.
    #
    # *directory* defaults to the current directory. *exit_code* is left out when
    # zero, *duration* when below *min_duration*.
    #
    # ```
    # puts Conchula.status(exit_code: 1, duration: 3.seconds)
    # ```
    def status : String
      Commands::StatusCommand.text(settings)
    end
  end
end

module Conchula::Commands
  # Where the user is and how the last command went, for `conchula status` and the edge of `conchula shell`.
  module StatusCommand
    alias Segment = Widgets::StatusLine::Segment

    record Styles,
      directory : Style = Style.new.foreground("6"),
      branch : Style = Style.new.foreground("5"),
      exit_code : Style = Style.new.foreground("1"),
      duration : Style = Style.new.foreground("241")

    # Commands that took less aren't worth a duration.
    MIN_DURATION = 1.second

    # Width a long directory is cut down to before the branch or the exit code is dropped.
    LEAST_DIRECTORY = 16

    # Enough for any branch name git can store.
    private HEAD_LIMIT  = 4096
    private HASH_LENGTH =    7

    private BASH_START = '\u0001'
    private BASH_END   = '\u0002'

    def self.run(v : CLI::Values) : Nil
      text = text(Settings.new(v))
      shell = v.string("shell")
      return Conchula.puts(text) if shell == "none"
      # A prompt is read through a pipe but shown on a terminal, so the colors are those of the terminal.
      # Without TMUX, no tmux process is started for every prompt.
      env = Conchula.context.env.reject("TMUX").merge({"TTY_FORCE" => "1"})
      stdout = Conchula.stdout
      stdout << escape(Ansi::Profile.detect(stdout, env).convert(text), shell)
      stdout.flush
    end

    # :nodoc:
    def self.text(settings : Settings) : String
      dir = directory(settings.directory)
      styles = Styles.new(settings.directory_style, settings.branch_style, settings.exit_code_style, settings.duration_style)
      line(dir, branch(dir), settings.exit_code, settings.duration, settings.min_duration, styles)
        .view(settings.width > 0 ? settings.width : nil)
    end

    def self.line(dir : String, branch : String?, code : Int32, duration : Time::Span,
                  min_duration : Time::Span = MIN_DURATION, styles : Styles = Styles.new,
                  pills : Bool = false) : Widgets::StatusLine
      left = [Segment.new(clean(Shell.place(dir)), styles.directory, 3, :start, least: LEAST_DIRECTORY, pill: pills)]
      left << Segment.new(clean(branch), styles.branch, 1, pill: pills) if branch
      right = [] of Segment
      right << Segment.new("exit #{code}", styles.exit_code, 2) unless code == 0
      right << Segment.new(Shell.duration(duration), styles.duration, 0) if duration > Time::Span.zero && duration >= min_duration
      Widgets::StatusLine.new(left: left, right: right)
    end

    # Returns the branch checked out in the repository around *dir*, the start of the commit's hash if there is no
    # branch, or nil outside a repository.
    def self.branch(dir : String) : String?
      path = Path.new(dir)
      loop do
        if head = head(path / ".git")
          return name(head)
        end
        parent = path.parent
        return nil if parent == path
        path = parent
      end
    end

    # Marks the escape sequences of *text* as taking no room, the way the line editor of *shell* wants it.
    def self.escape(text : String, shell : String) : String
      case shell
      when "zsh"
        text.gsub(/(?:\e\[[0-9;:]*m)+|%/) { |part| part == "%" ? "%%" : "%{#{part}%}" }
      when "bash"
        text.gsub(/(?:\e\[[0-9;:]*m)+/) { |part| "#{BASH_START}#{part}#{BASH_END}" }
      else
        text
      end
    end

    private def self.directory(given : String) : String
      return Conchula.context.path(given) unless given.empty?
      Conchula.context.dir || Dir.current
    rescue File::Error
      # The directory was deleted; a prompt still has to appear.
      Conchula.context["PWD"]? || ""
    end

    # File names and branch names may hold anything, escape sequences included.
    private def self.clean(text : String) : String
      text.scrub.gsub { |char| char.control? ? '?' : char }
    end

    private def self.name(head : String) : String?
      return head[0, HASH_LENGTH] unless ref = head.lchop?("ref: ")
      name = ref.lchop("refs/heads/")
      # What git writes for repositories that keep their refs elsewhere.
      name == ".invalid" ? nil : name
    end

    # The content of HEAD for a `.git` directory, or for the file that stands for one in a worktree or submodule.
    private def self.head(git : Path) : String?
      return nil unless info = File.info?(git)
      if info.file?
        return nil unless target = read(git).try(&.lchop?("gitdir: "))
        git = Path.new(target).expand(git.parent)
      end
      read(git / "HEAD")
    end

    private def self.read(path : Path) : String?
      return nil unless File.info?(path).try(&.file?)
      text = File.open(path) { |file| file.gets(HEAD_LIMIT) }
      text.try(&.scrub.strip).presence
    rescue IO::Error
      nil
    end
  end
end
