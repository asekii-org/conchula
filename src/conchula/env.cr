module Conchula
  # The names and values of environment variables, with older names as fallbacks for this program's own.
  module Env
    PREFIX = "CONCHULA_"
    # :nodoc:
    GUM_PREFIX = "GUM_"

    # Returns the variable *key* of *vars*, or nil when it is not set. A `CONCHULA_` variable that is not set falls back
    # to the one with the legacy prefix.
    def self.fetch(vars : Hash(String, String) | ENV.class, key : String) : String?
      vars[key]? || (key.starts_with?(PREFIX) ? vars[GUM_PREFIX + key.lchop(PREFIX)]? : nil)
    end

    # Returns the variables that point commands at the session listening on *path* with its log pane on *log*, under
    # both the current and the legacy prefix.
    def self.session(path : String, log : String) : Hash(String, String)
      {PREFIX, GUM_PREFIX}.each_with_object({} of String => String) do |prefix, vars|
        vars["#{prefix}SESSION"] = path
        vars["#{prefix}SESSION_LOG"] = log
      end
    end
  end
end
