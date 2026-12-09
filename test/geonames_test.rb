# frozen_string_literal: true

require 'test_helper'

# Geonames answers come from the canned XML in test/fixtures/geonames (WebMock);
# the committed test config supplies a dummy username.
class GeonamesTest < ActiveSupport::TestCase
  def test_geonames_lookup_from_id
    stub_geonames(hierarchy: { '4984500' => 'hierarchy_4984500.xml' })

    result = Geomash::Geonames.get_geonames_data('4984500')

    assert_equal '45.00473', result[:coords][:latitude]
    assert_equal '-84.14389', result[:coords][:longitude]
    assert_equal '45.00473,-84.14389', result[:coords][:combined]
    assert_equal '-84.18404', result[:coords][:box][:west]
    assert_equal '45.01697', result[:coords][:box][:north]
    assert_equal '-84.11884', result[:coords][:box][:east]
    assert_equal '44.9886', result[:coords][:box][:south]
    assert_equal 'Atlanta', result[:hier_geo][:ppla2]
    assert_equal 'Montmorency County', result[:hier_geo][:adm2]
    assert_equal 'Michigan', result[:hier_geo][:adm1]
    assert_equal 'United States', result[:hier_geo][:pcli]
    assert_equal 'North America', result[:hier_geo][:cont]
    assert_equal 'Earth', result[:hier_geo][:area]
  end

  def test_geonames_id_from_geo_hash
    stub_geonames(search: { 'Atlanta, Michigan, United States' => 'search_atlanta_michigan.xml' })
    geo_hash = { city_part: 'Atlanta', state_part: 'Michigan', country_part: 'United States',
                 original_term: 'Atlanta, Mich.', standardized_term: 'Atlanta, Mich.' }

    result = Geomash::Geonames.geonames_id_from_geo_hash(geo_hash)

    assert_equal '4984500', result[:id]
    assert_equal 'http://sws.geonames.org/4984500/about.rdf', result[:rdf]
    assert_equal false, result[:original_string_differs]
  end

  def test_geonames_id_from_geo_hash_drops_the_city_when_nothing_matches
    stub_geonames(search: { 'Nowhereville, Michigan, United States' => 'search_empty.xml',
                            'Michigan, United States' => 'search_empty.xml' })
    geo_hash = { city_part: 'Nowhereville', state_part: 'Michigan', country_part: 'United States',
                 original_term: 'Nowhereville, Mich.', standardized_term: 'Nowhereville, Mich.' }

    assert_nil Geomash::Geonames.geonames_id_from_geo_hash(geo_hash)
  end

  STATUS_XML = '<geonames><status message="user marker-user is not authorised" value="10"/></geonames>'
  STATUS_XML_NO_CODE = '<geonames><status message="marker-user over the limit"/></geonames>'
  NOWHERE = { city_part: 'Nowhereville', state_part: 'Michigan', country_part: 'United States',
              original_term: 'Nowhereville, Mich.', standardized_term: 'Nowhereville, Mich.' }.freeze

  def stub_geonames_search_body(body)
    stub_request(:get, %r{\Ahttp://api\.geonames\.org/search}).to_return(status: 200, body: body)
  end

  def test_a_status_error_answer_raises_a_generic_message_with_the_code
    stub_geonames_search_body(STATUS_XML)

    error = assert_raises(RuntimeError) { Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.dup) }

    assert_equal 'Geonames returned an error status (code 10)', error.message
    refute_includes error.message, 'marker-user'
    refute_includes error.message, 'test-user'
  end

  def test_a_status_error_answer_without_a_code_raises_a_generic_message
    stub_geonames_search_body(STATUS_XML_NO_CODE)

    error = assert_raises(RuntimeError) { Geomash::Geonames.geonames_id_from_geo_hash(NOWHERE.dup) }

    assert_equal 'Geonames returned an error status', error.message
  end

  def test_an_unknown_country_warns_through_the_geomash_logger
    stub_geonames_search_body('<geonames><totalResultsCount>0</totalResultsCount></geonames>')
    warnings = []
    logger = Object.new
    logger.define_singleton_method(:warn) { |message| warnings << message }
    geo_hash = NOWHERE.merge(city_part: nil, state_part: nil, country_part: 'Nowhereland')

    swap_singleton(Geomash, :logger, -> { logger }) do
      Geomash::Geonames.geonames_id_from_geo_hash(geo_hash)
    end

    assert_equal 1, warnings.size
    assert_includes warnings.first, 'Nowhereland'
    refute_includes warnings.first, 'test-user'
  end

  def test_an_unknown_country_needs_no_logger
    stub_geonames_search_body('<geonames><totalResultsCount>0</totalResultsCount></geonames>')
    geo_hash = NOWHERE.merge(city_part: nil, state_part: nil, country_part: 'Nowhereland')

    swap_singleton(Geomash, :logger, -> {}) do
      assert_nil Geomash::Geonames.geonames_id_from_geo_hash(geo_hash)
    end
  end
end
