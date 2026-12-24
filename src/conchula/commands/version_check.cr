module Conchula::Commands
  # `conchula version-check`: fails unless the reproduced gum release (`UPSTREAM_VERSION`) satisfies a semver constraint.
  module VersionCheck
    def self.run(v : CLI::Values) : Nil
      raw = v.string("constraint")
      constraint = begin
        Semver::Constraint.parse(raw)
      rescue ex : ArgumentError
        raise Error.new("could not parse range #{raw}: #{ex.message}")
      end
      current = UPSTREAM_VERSION
      version = Semver::Version.parse?(current) || raise Error.new("could not parse version #{current}: invalid semantic version")
      unless constraint.check(version)
        raise Error.new(%(gum version #{current.inspect} is not within given range #{raw.inspect}))
      end
    end
  end
end
