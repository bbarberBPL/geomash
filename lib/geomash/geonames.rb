# frozen_string_literal: true

module Geomash
  # Geonames lookups (hierarchy for an id, id for a parsed place) over the
  # public api.geonames.org web service.
  class Geonames
    BASE_URL = 'http://api.geonames.org'
    MAX_ATTEMPTS = 3
    RETRY_SLEEP = 60 # seconds

    # Countries the countries gem does not find by the names Geomash produces.
    COUNTRY_CODES = {
      'South Korea' => 'KR',
      'North Korea' => 'KP',
      'Republic of the Congo' => 'CG',
      'U.S. Virgin Islands' => 'VI',
      'The Bahamas' => 'BS'
    }.freeze

    class << self
      def geonames_username
        Geomash.config[:geonames_username] || '<username>'
      end

      def get_geonames_data(geoname_id)
        response = get('hierarchy', lang: 'en', style: 'FULL', geonameId: geoname_id)
        return {} if response.code == 500

        geonames = Nokogiri::Slop(response.body).geonames.geoname
        hier_geo = hierarchy_from(geonames)

        { coords: coords_from(geonames.last), hier_geo: hier_geo.presence }
      end

      def geonames_id_from_geo_hash(geo_hash)
        return nil if geonames_username == '<username>'

        geo_hash = geo_hash.clone
        terms = search_terms(geo_hash)
        response = get('search', lang: 'en', style: 'FULL', q: terms.join(', '), name_equals: terms.first.strip,
                                 country: country_code(geo_hash[:country_part]))
        raise 'Geonames server appears to not be responding' if response.code == 500

        parsed_xml = Nokogiri::XML(response.body)
        raise_on_error_status(parsed_xml)

        if no_results?(parsed_xml)
          retry_without_finest_part(geo_hash)
        else
          geoname_match(parsed_xml, geo_hash)
        end
      end

      private

      # GET +path+ with the username added to +params+. A 500 answer is retried
      # (after a pause) up to MAX_ATTEMPTS times; the last response is returned.
      def get(path, params)
        response = nil

        MAX_ATTEMPTS.times do |attempt|
          sleep(RETRY_SLEEP) if attempt.positive?
          response = Typhoeus::Request.get("#{BASE_URL}/#{path}",
                                           params: { username: geonames_username }.merge(params))
          break unless response.code == 500
        end

        response
      end

      # { fcode => toponymName } for each place of the hierarchy. In some cases geonames duplicates the
      # fcode keys (see fcode "area" of hierarchy?geonameId=6947909); a repeat is stored as "<fcode>2".
      def hierarchy_from(geonames)
        geonames.each_with_object({}) do |geoname, hier_geo|
          key = geoname.fcode.text.downcase
          key = "#{key}2" if hier_geo.key?(key.to_sym)
          hier_geo[key.to_sym] = geoname.toponymName.text
        end
      end

      # The last (most specific) place of the hierarchy supplies the coordinates.
      def coords_from(geoname)
        coords = { latitude: geoname.lat.text, longitude: geoname.lng.text }
        coords[:combined] = "#{coords[:latitude]},#{coords[:longitude]}"
        coords[:box] = box_from(geoname)
        coords
      end

      def box_from(geoname)
        { west: geoname.bbox.west.text, north: geoname.bbox.north.text,
          east: geoname.bbox.east.text, south: geoname.bbox.south.text }
      rescue StandardError
        {}
      end

      # Never both neighborhood and city.
      def search_terms(geo_hash)
        [geo_hash[:neighborhood_part].presence || geo_hash[:city_part].presence,
         geo_hash[:state_part].presence,
         geo_hash[:country_part].presence].compact
      end

      def country_code(country)
        COUNTRY_CODES.fetch(country) do
          lookup = ISO3166::Country.find_country_by_any_name(country)
          next lookup.alpha2 if lookup.present?

          Geomash.logger&.warn("WARNING [Geomash]: Could not find Country in geonames for: #{country}")
          ''
        end
      end

      # Generic text only: never the response body or the account name.
      def raise_on_error_status(parsed_xml)
        status = parsed_xml.at_xpath('//status')
        return unless status

        code = status['value'].to_s[/\A\d+\z/]
        raise "Geonames returned an error status#{" (code #{code})" if code}"
      end

      def no_results?(parsed_xml)
        count = parsed_xml.xpath('//totalResultsCount').first
        count.nil? || count.text == '0'
      end

      # Nothing found: try again without the neighborhood, or else without the city.
      def retry_without_finest_part(geo_hash)
        key = %i[neighborhood_part city_part].find { |part| geo_hash[part].present? }
        return nil unless key

        geonames_id_from_geo_hash(geo_hash.merge(key => nil)).presence
      end

      def geoname_match(parsed_xml, geo_hash)
        node = parsed_xml.xpath('//geonames/geoname/geonameId').first
        return nil unless node

        id = node.text
        { id: id,
          rdf: "http://sws.geonames.org/#{id}/about.rdf",
          original_string_differs: Geomash::Standardizer.parsed_and_original_check(geo_hash) }
      end
    end
  end
end
