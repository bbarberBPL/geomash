# frozen_string_literal: true

require 'digest'
require 'tmpdir'
require 'active_support'
require 'active_support/cache'

# Geomash parses free-text geographic strings; this file adds the cache setting and Cache.
module Geomash
  class << self
    attr_reader :cache_store

    # Process-wide store override. Takes what ActiveSupport::Cache.lookup_store
    # takes: a store, a Symbol (:file_store, :redis_cache_store ...) or an Array
    # such as [:memory_store, { size: 1024 }]. nil goes back to automatic.
    def cache_store=(store)
      @cache_store = (ActiveSupport::Cache.lookup_store(store) unless store.nil?)
    end

    # Rails.cache when Rails is loaded and has a cache, otherwise nil. A seam so
    # the no-Rails path can be exercised under Rails in tests.
    def rails_cache
      Rails.cache if defined?(Rails) && Rails.respond_to?(:cache)
    end
  end

  # A thin layer over an ActiveSupport cache store, used for Getty traffic.
  #
  # Keys are `geomash/v1/<namespace>/<sha256 of the parts>`, so no input text
  # (URLs, queries, anything credential-bearing) reaches the store. Only non-nil
  # results are written; "empty" results get the shorter cache_empty_ttl.
  # race_condition_ttl only helps with a stale entry, so fetch adds an
  # in-process single-flight guard for cold keys. Blocks may fetch other keys
  # (in a fixed namespace order); the same key inside its own block raises
  # ThreadError.
  #
  # Configuration (config/geomash.yml, all optional):
  #   cache_enabled:   false disables caching (only the literal false does)
  #   cache_ttl:       seconds, default 604_800 (7 days)
  #   cache_empty_ttl: seconds, default 3_600 (1 hour)
  #   cache_store:     a store name: memory (alias of memory_store), null_store,
  #                    file_store, redis_cache_store, mem_cache_store. Unset or
  #                    "rails": Rails.cache when loaded, else memory. Only a
  #                    name is read here; give connection options in Ruby with
  #                    Geomash.cache_store = [...].
  module Cache
    SCHEMA_VERSION = 'v1'
    DEFAULT_TTL = 604_800
    DEFAULT_EMPTY_TTL = 3_600
    RACE_CONDITION_TTL = 10
    MEMORY_STORE_BYTES = 32 * 1024 * 1024
    STORE_NAME = /\A[a-z][a-z_]*\z/
    STORE_LOCK = Mutex.new

    # One leader per key runs the block holding the key's mutex. Waiters block
    # until it finishes, hold nothing, then run their own fetch (warm cache after
    # a good leader; after a failed one they retry in parallel). Entries exist
    # only while someone holds or awaits them.
    class SingleFlight
      Entry = Struct.new(:mutex, :users)

      def initialize
        @guard = Mutex.new
        @entries = {}
      end

      # Taking and releasing the lock run with Thread#raise deferred, so an
      # interrupt cannot land between locking and the code that unlocks; the
      # wait for a leader and the block stay interruptible.
      def run(key)
        Thread.handle_interrupt(Object => :never) do
          entry = leader = nil
          begin
            entry = enter(key)
            leader = entry.mutex.try_lock
            Thread.handle_interrupt(Object => :immediate) do
              wait_for_leader(entry) unless leader
              yield
            end
          ensure
            entry.mutex.unlock if leader
            leave(key, entry) if entry
          end
        end
      end

      private

      def wait_for_leader(entry)
        entry.mutex.synchronize {} # raises ThreadError for same-key re-entry
      end

      def enter(key)
        @guard.synchronize { (@entries[key] ||= Entry.new(Mutex.new, 0)).tap { |entry| entry.users += 1 } }
      end

      def leave(key, entry)
        @guard.synchronize { @entries.delete(key) if (entry.users -= 1).zero? }
      end
    end

    SINGLE_FLIGHT = SingleFlight.new
    private_constant :SingleFlight, :SINGLE_FLIGHT, :STORE_LOCK, :STORE_NAME

    class << self
      def store
        Geomash.cache_store || configured_store
      end

      def key(namespace, *parts)
        "geomash/#{SCHEMA_VERSION}/#{namespace}/#{Digest::SHA256.hexdigest(parts.join("\0"))}"
      end

      def default_ttl = setting(:cache_ttl, DEFAULT_TTL)

      def empty_ttl = setting(:cache_empty_ttl, DEFAULT_EMPTY_TTL)

      def enabled? = setting(:cache_enabled, true) != false

      # Returns the cached value for (namespace, parts) or the block's value.
      # +empty+ gets the block's value and returns true to keep it only for empty_ttl.
      def fetch(namespace, *parts, ttl: default_ttl, empty: ->(_value) { false }, &block)
        cache = usable_store
        return yield unless cache

        key = key(namespace, *parts)
        SINGLE_FLIGHT.run(key) do
          cache.fetch(key, expires_in: ttl, race_condition_ttl: RACE_CONDITION_TTL,
                           compress: true, skip_nil: true) do |_name, write_options|
            value = yield
            write_options.expires_in = empty_ttl if !value.nil? && empty.call(value)
            value
          end
        end
      end

      # The stored value for (namespace, parts), or nil (also when caching is off).
      def read(namespace, *parts)
        usable_store&.read(key(namespace, *parts))
      end

      # Stores a non-nil +value+; a no-op when caching is off or +value+ is nil.
      def write(namespace, *parts, value:, ttl: default_ttl)
        cache = usable_store
        cache.write(key(namespace, *parts), value, expires_in: ttl, compress: true) if cache && !value.nil?
        nil
      end

      # Removes the entry for (namespace, parts); a no-op when caching is off.
      def delete(namespace, *parts)
        usable_store&.delete(key(namespace, *parts))
        nil
      end

      private

      # The store, or nil when caching is off (disabled or a NullStore).
      def usable_store
        cache = store if enabled?
        cache unless cache.is_a?(ActiveSupport::Cache::NullStore)
      end

      def configured_store
        name = setting(:cache_store, nil).to_s
        return Geomash.rails_cache || named_store('memory_store') if name.empty? || name == 'rails'

        named_store(name)
      end

      # One store per name per process, built by lookup_store. The error names
      # the setting only, never its value.
      def named_store(name)
        name = 'memory_store' if name == 'memory'
        STORE_LOCK.synchronize do
          (@named_stores ||= {})[name] ||= ActiveSupport::Cache.lookup_store(*store_arguments(name))
        end
      rescue StandardError, LoadError
        raise ArgumentError, 'cache_store is not a supported store name (or its gem is not available)'
      end

      def store_arguments(name)
        raise ArgumentError, 'invalid name' unless STORE_NAME.match?(name)

        case name
        when 'memory_store' then [:memory_store, { size: MEMORY_STORE_BYTES }]
        when 'file_store' then [:file_store, File.join(Dir.tmpdir, 'geomash-cache')]
        else [name.to_sym]
        end
      end

      def setting(name, default)
        value = Geomash.config[name]
        value.nil? ? default : value
      end
    end
  end
end
