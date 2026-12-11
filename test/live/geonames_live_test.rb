# frozen_string_literal: true

require 'test_helper'

# Opt-in checks against the real api.geonames.org (run with `bundle exec rake geonames:live`).
# Not part of the default suite: it needs the network and a Geonames account whose
# username is read from GEOMASH_LIVE_GEONAMES_USERNAME. The username is never printed.
class GeonamesLiveTest < ActiveSupport::TestCase
  def setup
    super
    @username = ENV.fetch('GEOMASH_LIVE_GEONAMES_USERNAME', nil)
    skip 'set GEOMASH_LIVE_GEONAMES_USERNAME to run the live Geonames checks' if @username.to_s.empty?

    VCR.turn_off!(ignore_cassettes: true)
    WebMock.disable_net_connect!(allow: 'api.geonames.org')
    Geomash.cache_store = ActiveSupport::Cache::MemoryStore.new
  end

  def teardown
    WebMock.disable_net_connect!
    VCR.turn_on!
    Geomash.cache_store = nil
    super
  end

  def test_hierarchy_for_boston
    data = with_username { Geomash::Geonames.get_geonames_data('4930956') }

    assert_equal 'Massachusetts', data[:hier_geo][:adm1] # rubocop:disable Naming/VariableNumber
    assert_equal 'United States', data[:hier_geo][:pcli]
    assert_in_delta 42.36, data[:coords][:latitude].to_f, 0.1
  end

  def test_search_finds_boston_and_the_second_call_is_cached
    geo_hash = { city_part: 'Boston', state_part: 'Massachusetts', country_part: 'United States',
                 original_term: 'Boston, Massachusetts', standardized_term: 'Boston, Massachusetts' }

    first = with_username { Geomash::Geonames.geonames_id_from_geo_hash(geo_hash.dup) }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    second = with_username { Geomash::Geonames.geonames_id_from_geo_hash(geo_hash.dup) }

    assert_equal '4930956', first[:id]
    assert_equal first, second
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 0.2
  end

  private

  def with_username(&)
    swap_singleton(Geomash::Geonames, :geonames_username, -> { @username }, &)
  end
end
