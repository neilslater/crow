# frozen_string_literal: true

require ARGV.fetch(0)

# Simulates process death after binary replacement but before stamp publication.
module InterruptPublication
  def atomic(path, bytes)
    super
    Process.exit!(73) if path.end_with?(RbConfig::CONFIG.fetch('DLEXT'))
  end
end

CrowGenerated::ManagedLab::Runtime.singleton_class.prepend(InterruptPublication)
CrowGenerated::ManagedLab::Driver.compile(root: ARGV.fetch(1))
