# frozen_string_literal: true

module Geomash
  module Getty
    # Maps a Getty AAT place-type id to the +hier_geo+ key it fills.
    #
    # One table for both the place itself and its ancestors. The national
    # district type (300387081) is the only id that depends on the place's
    # label, so it is handled in code rather than in the table.
    module PlaceTypeMap
      # "facets (controlled vocabulary)": the top-level World element. It has
      # no +hier_geo+ key; callers report it as the non-hierarchical "World".
      WORLD_TYPE_ID = '300386699'

      # National districts: the District of Columbia is a state, any other
      # national district is a territory.
      NATIONAL_DISTRICT_ID = '300387081'
      DISTRICT_OF_COLUMBIA = 'District of Columbia'

      # AAT id => hier_geo key. Each group is annotated with the AAT terms.
      GROUPS = {
        # inhabited places, cities
        city: %w[300008347 300008389],
        # neighborhoods, parishes, parts of inhabited places
        city_section: %w[300000745 300000778 300387331],
        continent: %w[300128176],
        # nations, autonomous areas, countries
        country: %w[300128207 300387130 300387506],
        province: %w[300000774],
        # regions, unions, semi-independent political entities,
        # autonomous communities, autonomous regions
        region: %w[300236112 300182722 300387194 300387052 300387113 300387107],
        # states, departments, governorates
        state: %w[300000776 300000772 300235093],
        # territories, dependent states, union territories
        territory: %w[300135982 300387176 300387122],
        # counties, parishes, unitary authorities
        county: %w[300000771 300387092 300387071],
        island: %w[300008791 300387062],
        # general regions, administrative divisions, island groups, mountain
        # ranges and systems, nature reserves, peninsulas, regional divisions,
        # sand bars, senatorial districts, subdivisions, valleys, districts...
        area: %w[300387575 300387346 300167671 300387178 300387082 300387173
                 300055621 300386853 300386831 300386832 300008178 300008804
                 300387131 300132348 300387085 300387198 300008761 300387064
                 300000705]
      }.freeze

      TABLE = GROUPS.each_with_object({}) do |(key, ids), table|
        ids.each { |id| table[id.freeze] = key }
      end.freeze

      # @param aat_id [String, Integer, nil] numeric AAT id of the place type
      # @param label [String, nil] the place's label (only used for national districts)
      # @return [Symbol, nil] the +hier_geo+ key, or nil when the type is unmapped
      def self.hier_key(aat_id, label = nil)
        id = aat_id.to_s
        return national_district_key(label) if id == NATIONAL_DISTRICT_ID

        TABLE[id]
      end

      def self.national_district_key(label)
        label == DISTRICT_OF_COLUMBIA ? :state : :territory
      end
      private_class_method :national_district_key
    end
  end
end
