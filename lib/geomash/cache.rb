# frozen_string_literal: true

require 'digest'
require 'active_support'
require 'active_support/cache'

# Geomash parses free-text geographic strings; this file adds the cache setting and Cache.
module Geomash
  # Process-wide override for the cache store (nil means "choose automatically",
  # see Geomash::Cache.store). Intended for host apps and tests.
  class << self
    attr_accessor :cache_store

    # Rails.cache when Rails is loaded and has a cache, otherwise nil. A seam so
    # the no-Rails path can be exercised under Rails in tests.
    def rails_cache
      Rails.cache if defined?(Rails) && Rails.respond_to?(:cache)
    end
  end

  # Thin wrapper over an ActiveSupport cache store used for Getty traffic.
  #
  # Keys are `geomash/v1/<namespace>/<sha256 of the parts>`, so no input text
  # (URLs, query text, anything that could carry credentials) ever reaches the
  # store. Only successful, non-nil results are written; a block that raises
  # writes nothing. "Empty" results (e.g. a SPARQL query with no match) are
  # written with a shorter TTL.
  #
  # Concurrent fetches of one key in a process are coalesced (see KeyLocks).
  # Blocks may call Cache.fetch for other keys, but must nest in a fixed
  # namespace order (outer to inner, never the reverse); the same key from
  # inside its own block raises ThreadError. The lock is a best-effort
  # in-process guard; shared stores keep race_condition_ttl as the
  # cross-process protection.
  #
  # Configuration (config/geomash.yml, all optional):
  #   cache_enabled:   false disables caching (only the literal false does)
  #   cache_ttl:       seconds, default 604_800 (7 days)
  #   cache_empty_ttl: seconds, default 3_600 (1 hour)
  #   cache_store:     "memory" forces the in-process store; anything else
  #                    means Rails.cache when Rails is loaded, else memory
  module Cache
    SCHEMA_VERSION = 'v1'
    DEFAULT_TTL = 604_800
    DEFAULT_EMPTY_TTL = 3_600
    RACE_CONDITION_TTL = 10
    MEMORY_STORE_BYTES = 32 * 1024 * 1024

    # Per-key, in-process single-flight. ActiveSupport's race_condition_ttl
    # only protects against stampedes on a *stale* entry; on a cold miss every
    # thread would call the block. The first thread to find a key unlocked (the
    # "leader") holds that key's lock while it runs the block. Any other thread
    # (a "waiter") blocks until the leader finishes, releases the lock at once,
    # and then runs its own work without holding it: after a successful leader
    # the cache is warm, and after a failed or nil-returning leader (never
    # cached) the waiters retry in parallel instead of queueing one after
    # another. Slots exist only while someone holds or awaits them.
    #
    # This is a best-effort guard for one process. Shared stores keep
    # race_condition_ttl as the cross-process protection.
    #
    # Nesting rules (a leader holds its key lock while its block runs):
    # fetches must nest in a fixed namespace order, outer to inner, never the
    # reverse, otherwise two threads can each hold one key and wait on the
    # other. Re-entering the same key from inside its own block raises
    # ThreadError (and releases the lock as the error unwinds).
    class KeyLocks
      Slot = Struct.new(:mutex, :users)

      def initialize
        @guard = Mutex.new
        @slots = {}
      end

      # Slot bookkeeping and taking the lock run with asynchronous interrupts
      # (Thread#raise, Timeout) deferred, so one cannot arrive between taking
      # the lock and entering the code that releases it; they are allowed
      # again while waiting for a leader and inside the caller's block.
      def synchronize(key, &)
        Thread.handle_interrupt(Object => :never) do
          slot = nil
          begin
            slot = acquire_slot(key)
            if slot.mutex.try_lock
              lead(slot, &)
            else
              wait_for_leader(slot, &)
            end
          ensure
            release_slot(key, slot) if slot
          end
        end
      end

      private

      def lead(slot, &)
        Thread.handle_interrupt(Object => :immediate, &)
      ensure
        slot.mutex.unlock
      end

      def wait_for_leader(slot)
        Thread.handle_interrupt(Object => :immediate) do
          slot.mutex.synchronize {} # wait for the leader, hold nothing
          yield
        end
      end

      def acquire_slot(key)
        @guard.synchronize do
          slot = (@slots[key] ||= Slot.new(Mutex.new, 0))
          slot.users += 1
          slot
        end
      end

      def release_slot(key, slot)
        @guard.synchronize do
          slot.users -= 1
          @slots.delete(key) if slot.users.zero?
        end
      end
    end

    MEMORY_STORE_LOCK = Mutex.new
    KEY_LOCKS = KeyLocks.new
    private_constant :MEMORY_STORE_LOCK, :KEY_LOCKS

    class << self
      def store
        Geomash.cache_store || configured_store
      end

      def key(namespace, *parts)
        "geomash/#{SCHEMA_VERSION}/#{namespace}/#{Digest::SHA256.hexdigest(parts.join("\0"))}"
      end

      def default_ttl
        setting(:cache_ttl, DEFAULT_TTL)
      end

      def empty_ttl
        setting(:cache_empty_ttl, DEFAULT_EMPTY_TTL)
      end

      def enabled?
        setting(:cache_enabled, true) != false
      end

      # Returns the cached value for (namespace, parts) or the block's value.
      # +empty+ receives the block's value and returns true when it should be
      # kept only for empty_ttl.
      def fetch(namespace, *parts, ttl: default_ttl, empty: ->(_value) { false }, &block)
        return yield unless enabled?

        cache = store
        return yield if cache.is_a?(ActiveSupport::Cache::NullStore)

        key = key(namespace, *parts)
        KEY_LOCKS.synchronize(key) do
          cache.fetch(key, expires_in: ttl, race_condition_ttl: RACE_CONDITION_TTL,
                           compress: true, skip_nil: true) do |_name, write_options|
            value = yield
            write_options.expires_in = empty_ttl if !value.nil? && empty.call(value)
            value
          end
        end
      end

      # Returns the value stored for (namespace, parts), or nil. Honors the same
      # rules as fetch: nil when caching is disabled or the store is a NullStore.
      def read(namespace, *parts)
        cache = usable_store
        cache&.read(key(namespace, *parts))
      end

      # Stores a non-nil +value+ for (namespace, parts). A no-op when caching is
      # disabled, the store is a NullStore, or +value+ is nil (like fetch, nil is
      # never cached).
      def write(namespace, *parts, value:, ttl: default_ttl)
        cache = usable_store
        return if cache.nil? || value.nil?

        cache.write(key(namespace, *parts), value, expires_in: ttl, compress: true)
        nil
      end

      # Removes the entry for (namespace, parts). A no-op when disabled or on a
      # NullStore.
      def delete(namespace, *parts)
        cache = usable_store
        cache&.delete(key(namespace, *parts))
        nil
      end

      private

      # The store to use, or nil when caching is off (disabled or NullStore).
      def usable_store
        return unless enabled?

        cache = store
        cache unless cache.is_a?(ActiveSupport::Cache::NullStore)
      end

      def configured_store
        return memory_store if setting(:cache_store, nil).to_s == 'memory'

        Geomash.rails_cache || memory_store
      end

      # One bounded store per process, created under a lock.
      def memory_store
        @memory_store || MEMORY_STORE_LOCK.synchronize do
          @memory_store ||= ActiveSupport::Cache::MemoryStore.new(size: MEMORY_STORE_BYTES)
        end
      end

      def setting(name, default)
        value = Geomash.config[name]
        value.nil? ? default : value
      end
    end
  end
end
