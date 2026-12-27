module Passkit
  class Device < ActiveRecord::Base
    validates_uniqueness_of :identifier

    has_many :registrations, foreign_key: :passkit_device_id
    has_many :passes, through: :registrations

    # The row of a device, created the first time. A device new to us (a restored iPhone, an
    # Apple Watch) registers all its passes at once: without a lock those requests either
    # each insert a row or fail the uniqueness validation, and that pass is not registered.
    def self.register!(identifier, push_token:)
      find_by(identifier: identifier) || transaction do
        lock_identifier(identifier)
        # uncached: the same query just ran, and the query cache would answer nil again.
        uncached { find_by(identifier: identifier) } || create!(identifier: identifier, push_token: push_token)
      end
    end

    # Held until the transaction ends, only against requests of the same device. Databases
    # without advisory locks keep the validation as their only guard.
    def self.lock_identifier(identifier)
      return unless connection.adapter_name.match?(/postg/i)

      connection.execute("SELECT pg_advisory_xact_lock(hashtext(#{connection.quote("passkit_devices:#{identifier}")}))")
    end
    private_class_method :lock_identifier
  end
end
