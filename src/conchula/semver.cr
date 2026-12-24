module Conchula
  # Semantic versions and constraints with Masterminds/semver v3 semantics.
  module Semver
    # A semantic version such as `1.2.3-beta.1+build`.
    struct Version
      include Comparable(Version)

      REGEX = /^v?(0|[1-9]\d*)(?:\.(0|[1-9]\d*))?(?:\.(0|[1-9]\d*))?(?:-((?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*))?(?:\+([0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*))?$/

      getter major : UInt64
      getter minor : UInt64
      getter patch : UInt64
      getter pre : String
      getter metadata : String

      def initialize(@major, @minor, @patch, @pre = "", @metadata = "")
      end

      # Returns the version *str* names, or nil when it is no semantic version.
      def self.parse?(str : String) : Version?
        m = REGEX.match(str) || return nil
        new(m[1].to_u64, m[2]?.try(&.to_u64) || 0_u64, m[3]?.try(&.to_u64) || 0_u64, m[4]? || "", m[5]? || "")
      rescue OverflowError
        nil
      end

      def <=>(other : Version) : Int32
        c = {@major, @minor, @patch} <=> {other.major, other.minor, other.patch}
        return c unless c == 0
        return 0 if @pre.empty? && other.pre.empty?
        return 1 if @pre.empty?
        return -1 if other.pre.empty?
        Semver.compare_prerelease(@pre, other.pre)
      end

      def to_s(io : IO) : Nil
        io << @major << '.' << @minor << '.' << @patch
        io << '-' << @pre unless @pre.empty?
        io << '+' << @metadata unless @metadata.empty?
      end
    end

    # :nodoc:
    def self.compare_prerelease(a : String, b : String) : Int32
      ap = a.split('.')
      bp = b.split('.')
      Math.max(ap.size, bp.size).times do |i|
        d = compare_pre_part(ap[i]? || "", bp[i]? || "")
        return d unless d == 0
      end
      0
    end

    private def self.compare_pre_part(s : String, o : String) : Int32
      return 0 if s == o
      return -1 if s.empty?
      return 1 if o.empty?
      si = s.to_u64?
      oi = o.to_u64?
      if si.nil? && oi.nil?
        s > o ? 1 : -1
      elsif oi.nil?
        -1
      elsif si.nil?
        1
      else
        si > oi ? 1 : -1
      end
    end

    # A set of alternatives (`||`), each a list of comparisons that must all hold.
    class Constraint
      CV  = %q{v?([0-9|x|X|\*]+)(\.[0-9|x|X|\*]+)?(\.[0-9|x|X|\*]+)?(-([0-9A-Za-z\-]+(\.[0-9A-Za-z\-]+)*))?(\+([0-9A-Za-z\-]+(\.[0-9A-Za-z\-]+)*))?}
      OPS = %q{=||!=|>|<|>=|=>|<=|=<|~|~>|\^}

      SINGLE = Regex.new("^\\s*(#{OPS})\\s*(#{CV})\\s*$")
      RANGE  = Regex.new("\\s*(#{CV})\\s+-\\s+(#{CV})\\s*")
      FIND   = Regex.new("(#{OPS})\\s*(#{CV})")
      VALID  = Regex.new("^(\\s*(#{OPS})\\s*(#{CV})\\s*)((?:\\s+|,\\s*)(#{OPS})\\s*(#{CV})\\s*)*$")

      private record Term, op : String, orig : String, con : Version, dirty : Bool, minor_dirty : Bool, patch_dirty : Bool

      def initialize(@alternatives : Array(Array(Term)), @has_pre : Array(Bool))
      end

      # Returns the constraint *str* describes.
      #
      # Raises `ArgumentError` with Masterminds' message (`improper constraint: "x"`) when malformed.
      def self.parse(str : String) : Constraint
        alternatives = [] of Array(Term)
        has_pre = [] of Bool
        rewrite_range(str).split("||").each do |alt|
          raise ArgumentError.new("improper constraint: #{CLI.go_quote(alt)}") unless VALID.matches?(alt)
          parts = alt.scan(FIND).map(&.[0])
          parts = [alt] if parts.empty?
          terms = parts.map { |p| parse_term(p) }
          alternatives << terms
          has_pre << terms.any? { |t| !t.con.pre.empty? }
        end
        new(alternatives, has_pre)
      end

      private def self.rewrite_range(str : String) : String
        out = str
        str.scan(RANGE) do |m|
          out = out.sub(m[0], ">= #{m[1]}, <= #{m[11]} ")
        end
        out
      end

      private def self.parse_term(str : String) : Term
        m = SINGLE.match(str) || raise ArgumentError.new("improper constraint: #{CLI.go_quote(str)}")
        op = m[1]
        orig = m[2]
        major = m[3]
        minor = m[4]? || ""
        patch = m[5]? || ""
        pre = m[6]? || ""
        dirty = minor_dirty = patch_dirty = false
        ver = orig
        if x?(major) || major.empty?
          ver = "0.0.0#{pre}"
          dirty = true
        elsif x?(minor.lchop('.')) || minor.empty?
          ver = "#{major}.0.0#{pre}"
          dirty = minor_dirty = true
        elsif x?(patch.lchop('.')) || patch.empty?
          ver = "#{major}#{minor}.0#{pre}"
          dirty = patch_dirty = true
        end
        con = Version.parse?(ver) || raise ArgumentError.new("constraint parser error")
        Term.new(op, orig, con, dirty, minor_dirty, patch_dirty)
      end

      private def self.x?(s : String) : Bool
        s == "x" || s == "X" || s == "*"
      end

      # Returns whether *v* satisfies one of the alternatives.
      def check(v : Version) : Bool
        @alternatives.each_with_index.any? do |(terms, i)|
          terms.all? { |t| check_term(t, v, @has_pre[i]) }
        end
      end

      private def check_term(c : Term, v : Version, include_pre : Bool) : Bool
        return false if !v.pre.empty? && !include_pre
        case c.op
        when "", "="
          c.dirty ? tilde(c, v) : v == c.con
        when "!="       then not_equal(c, v)
        when ">"        then greater(c, v)
        when "<"        then v < c.con
        when ">=", "=>" then v >= c.con
        when "<=", "=<" then less_equal(c, v)
        when "~", "~>"  then tilde(c, v)
        when "^"        then caret(c, v)
        else                 false
        end
      end

      private def not_equal(c : Term, v : Version) : Bool
        if c.dirty
          return true if c.con.major != v.major
          if c.con.minor != v.minor && !c.minor_dirty
            return true
          elsif c.minor_dirty
            return false
          elsif c.con.patch != v.patch && !c.patch_dirty
            return true
          elsif c.patch_dirty
            return Semver.compare_prerelease(v.pre, c.con.pre) != 0 if !v.pre.empty? || !c.con.pre.empty?
            return false
          end
        end
        v != c.con
      end

      private def greater(c : Term, v : Version) : Bool
        return v > c.con unless c.dirty
        return true if v.major > c.con.major
        return false if v.major < c.con.major || c.minor_dirty
        return v.minor > c.con.minor if c.patch_dirty
        v > c.con
      end

      private def less_equal(c : Term, v : Version) : Bool
        return v <= c.con unless c.dirty
        return false if v.major > c.con.major
        return false if v.major == c.con.major && v.minor > c.con.minor && !c.minor_dirty
        true
      end

      private def tilde(c : Term, v : Version) : Bool
        return false if v < c.con
        return true if c.con.major == 0 && c.con.minor == 0 && c.con.patch == 0 && !c.minor_dirty && !c.patch_dirty
        return false if v.major != c.con.major
        return false if v.minor != c.con.minor && !c.minor_dirty
        true
      end

      private def caret(c : Term, v : Version) : Bool
        return false if v < c.con
        return v.major == c.con.major if c.con.major > 0 || c.minor_dirty
        return false if c.con.major == 0 && v.major > 0
        return v.minor == c.con.minor if c.con.minor > 0 || c.patch_dirty
        return false if c.con.minor == 0 && v.minor > 0
        c.con.patch == v.patch
      end
    end
  end
end
