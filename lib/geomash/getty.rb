# frozen_string_literal: true

module Geomash
  # Access to Getty's Linked Art / SPARQL service.
  module Getty
    # Base class for everything Getty-related that can go wrong.
    class Error < StandardError; end

    # Retries were exhausted, or Getty answered with a non-retryable failure.
    class UnavailableError < Error; end

    # Getty has no record for the requested id.
    class NotFoundError < Error; end

    # Internal signal for a 3xx answer, always rescued inside Client. It carries
    # the Location value for the caller to inspect, never to report.
    class Redirected < Error
      attr_reader :location

      def initialize(message, location)
        super(message)
        @location = location
      end
    end
    private_constant :Redirected
  end
end

require 'geomash/getty/vocab'
require 'geomash/getty/client'
require 'geomash/getty/hierarchy_builder'
require 'geomash/getty/linked_art_place'
require 'geomash/getty/ancestor_resolver'
require 'geomash/getty/sparql'
require 'geomash/getty/id_lookup'
