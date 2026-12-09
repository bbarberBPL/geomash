# frozen_string_literal: true

require 'test_helper'

class GettyPlaceTypeMapTest < ActiveSupport::TestCase
  PlaceTypeMap = Geomash::Getty::PlaceTypeMap

  # Written out by hand from the two legacy `case tgn_term_type` statements in
  # the pre-refactor lib/geomash/tgn.rb (own-place and ancestor branches),
  # deliberately NOT derived from the implementation table.
  LEGACY_IDS_BY_KEY = {
    city: %w[300008347 300008389],
    city_section: %w[300000745 300000778 300387331],
    continent: %w[300128176],
    country: %w[300128207 300387130 300387506],
    province: %w[300000774],
    region: %w[300236112 300182722 300387194 300387052 300387113 300387107],
    state: %w[300000776 300000772 300235093],
    territory: %w[300135982 300387176 300387122],
    county: %w[300000771 300387092 300387071],
    island: %w[300008791 300387062],
    area: %w[300387575 300387346 300167671 300387178 300387082 300387173 300055621
             300386853 300386831 300386832 300008178 300008804 300387131 300132348
             300387085 300387198 300008761 300387064 300000705]
  }.freeze

  NATIONAL_DISTRICT_ID = '300387081'

  test 'every id from the legacy case statements maps to its legacy key' do
    LEGACY_IDS_BY_KEY.each do |key, ids|
      ids.each do |id|
        assert_equal key, PlaceTypeMap.hier_key(id, 'Some Place'), "AAT #{id} should map to #{key.inspect}"
      end
    end
  end

  test 'the table contains exactly the legacy ids (plus nothing else)' do
    expected = LEGACY_IDS_BY_KEY.values.flatten

    assert_equal expected.sort, PlaceTypeMap::TABLE.keys.sort
    assert_equal expected.size, expected.uniq.size, 'legacy data written out in this test has a duplicate id'
  end

  test 'only the allowed hier_geo keys are ever produced' do
    allowed = %i[city city_section continent country province region state territory county island area]

    assert_empty PlaceTypeMap::TABLE.values.uniq - allowed
  end

  test 'table is frozen, with String keys and Symbol values' do
    assert_predicate PlaceTypeMap::TABLE, :frozen?
    assert(PlaceTypeMap::TABLE.keys.all? { |k| k.is_a?(String) && k.frozen? })
    assert(PlaceTypeMap::TABLE.values.all?(Symbol))
  end

  test 'spot checks from the brief' do
    assert_equal :city, PlaceTypeMap.hier_key('300008347', 'x')
    assert_equal :country, PlaceTypeMap.hier_key('300128207', 'x')
  end

  test 'national district is a state only for the District of Columbia' do
    assert_equal :state, PlaceTypeMap.hier_key(NATIONAL_DISTRICT_ID, 'District of Columbia')
    assert_equal :territory, PlaceTypeMap.hier_key(NATIONAL_DISTRICT_ID, 'Federal Capital Territory')
    assert_equal :territory, PlaceTypeMap.hier_key(NATIONAL_DISTRICT_ID, 'district of columbia'), 'exact match only'
    assert_equal :territory, PlaceTypeMap.hier_key(NATIONAL_DISTRICT_ID, nil)
  end

  test 'unknown, blank and nil ids map to nil' do
    assert_nil PlaceTypeMap.hier_key('300000000', 'x')
    assert_nil PlaceTypeMap.hier_key('', 'x')
    assert_nil PlaceTypeMap.hier_key(nil, 'x')
  end

  test 'world type id is exposed and has no hier key' do
    assert_equal '300386699', PlaceTypeMap::WORLD_TYPE_ID
    assert_nil PlaceTypeMap.hier_key(PlaceTypeMap::WORLD_TYPE_ID, 'World')
  end

  test 'label argument is optional' do
    assert_equal :city, PlaceTypeMap.hier_key('300008347')
  end
end
