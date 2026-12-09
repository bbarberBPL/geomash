# frozen_string_literal: true

module Geomash
  module Getty
    # Builds the SPARQL query strings sent to Getty's endpoint. Pure: this
    # module never makes a request (see Getty::Client for that).
    #
    # Getty's SPARQL data is CIDOC-CRM shaped. A place (+tgn:<id>+) carries:
    # +rdfs:label+ (the preferred English-or-best label, one per place, no
    # language tag), +crm:P190_has_symbolic_content+ (its numeric TGN id, an
    # xsd:integer), +crm:P89_falls_within+ (parents; a place can have more than
    # one, e.g. the United States also falls within a trade-agreement node),
    # +crm:P168_place_is_defined_by+ (WKT point), +crm:P1_is_identified_by+
    # (its own id node plus one Name node per term, +tgn:term/<n>+) and
    # +crm:P2_has_type+ (AAT concepts; place types are mixed in with unrelated
    # classifications such as "physical features" or "Getty Vocabularies
    # Identifier").
    #
    # Every value that is not a digit-validated id enters a query through
    # {.literal} (directly or via {.exact_label_filter}).
    module Sparql
      PREFIXES = <<~SPARQL
        PREFIX crm: <http://www.cidoc-crm.org/cidoc-crm/>
        PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
        PREFIX tgn: <http://vocab.getty.edu/tgn/>
        PREFIX aat: <http://vocab.getty.edu/aat/>
      SPARQL

      # AAT "place types": the concept that classifies the real place-type
      # concepts (state, county, inhabited place, ...).
      PLACE_TYPES_CONCEPT = '300435109'

      # AAT "English": the language of the English preferred name.
      ENGLISH = '300388277'

      VARIABLE_NAME = /\A[a-z_][a-z0-9_]*\z/i
      NUMERIC_ID = /\A\d+\z/
      LITERAL_SPECIALS = /[\\"\u0000-\u001F\u007F]/
      NAMED_ESCAPES = {
        '\\' => '\\\\', '"' => '\\"', "\n" => '\\n', "\r" => '\\r', "\t" => '\\t'
      }.freeze

      # Upper bounds that keep a runaway query small.
      ANCESTOR_ROW_LIMIT = 500
      SEARCH_ROW_LIMIT = 5
      MAX_PATH_DEPTH = 5

      module_function

      # A double-quoted SPARQL string literal for +string+ (nil is treated as
      # empty). Escapes backslash, double quote, newline, carriage return and
      # tab; any other control character becomes a +\uXXXX+ escape. Single
      # quotes need no escaping inside double quotes.
      def literal(string)
        escaped = string.to_s.scrub.gsub(LITERAL_SPECIALS) do |char|
          NAMED_ESCAPES.fetch(char) { format('\\u%04X', char.ord) }
        end
        %("#{escaped}")
      end

      # Case-insensitive exact match of +?var+ against +text+. Deliberately
      # not a regex, so +.+, +(+ or +*+ in +text+ are plain characters.
      def exact_label_filter(var, text)
        name = var.to_s
        raise ArgumentError, "invalid SPARQL variable name: #{name.inspect}" unless VARIABLE_NAME.match?(name)

        "FILTER(LCASE(STR(?#{name})) = #{literal(text.to_s.downcase)})"
      end

      # Every ancestor of a place, one row per (ancestor, place type, parent).
      #
      # Columns: +?ancestor+ (TGN IRI), +?label+ (its +rdfs:label+, a single
      # value per place), +?label_en+ (its preferred English name, unbound when
      # there is none), +?type+ (AAT IRI of one of its place types) and
      # +?parent+ (one of the ancestor's own immediate parents, unbound for the
      # top of the tree).
      #
      # Learned from the live data:
      # * +crm:P89_falls_within+ is the parent link, so the transitive path
      #   +crm:P89_falls_within+ (one or more steps) walks every ancestor in one query. It follows
      #   every parent, so non-geographic branches come back too ("North
      #   American Free Trade Agreement", "Top of the TGN hierarchy"); their
      #   types are not hier_geo types. +?parent+ lets the caller follow the
      #   chain upward from the place's own parent and ignore such branches.
      # * +?type crm:P2_has_type aat:300435109+ keeps only real place-type
      #   concepts and drops the unrelated classifications.
      # * A place can still have several place types (Florida: 300000776 state
      #   and 300387064), so an ancestor may appear in several rows. The
      #   endpoint's data does NOT say which type is the preferred one: the
      #   "preferred" assignments (aat:300460407) exist only as blank nodes
      #   without a link to the place or the type. Callers that need exactly one
      #   type per ancestor must choose it themselves.
      # * +?label+ (+rdfs:label+) is the preferred name in the place's own
      #   language (Italia, Zhongguo, Iritriyā). The English preferred name
      #   (Italy, China, Eritrea) is a separate Name node: language English
      #   (+crm:P72_has_language+) that carries a preferred-term attribution
      #   (+crm:P140i_was_attributed_by+); other English names have no
      #   attribution. It is optional, so +?label_en+ can be unbound.
      # * Row order is arbitrary. An ancestor with no place type matching the
      #   join does not appear.
      def ancestors_query(tgn_id)
        id = numeric_id!(tgn_id, 'TGN id')
        <<~SPARQL
          #{PREFIXES}SELECT ?ancestor ?label ?label_en ?type ?parent WHERE {
            tgn:#{id} crm:P89_falls_within+ ?ancestor .
            ?ancestor rdfs:label ?label ;
                      crm:P2_has_type ?type .
            ?type crm:P2_has_type aat:#{PLACE_TYPES_CONCEPT} .
            OPTIONAL { ?ancestor crm:P89_falls_within ?parent }
            OPTIONAL {
              ?ancestor crm:P1_is_identified_by ?name .
              ?name crm:P72_has_language aat:#{ENGLISH} ;
                    crm:P140i_was_attributed_by ?assignment ;
                    crm:P190_has_symbolic_content ?label_en
            }
          } LIMIT #{ANCESTOR_ROW_LIMIT}
        SPARQL
      end

      # Finds TGN ids of places whose label equals +label+ (case-insensitive,
      # exact), that have one of the AAT place types +type_ids+ and that fall
      # within every TGN place in +within+.
      #
      # Column: +?id+ (the numeric TGN id, an xsd:integer literal).
      #
      # Learned from the live data:
      # * The numeric id is +crm:P190_has_symbolic_content+ on the place.
      # * +crm:P2_has_type+ lists unrelated classifications next to the place
      #   type, so the type is matched with +FILTER(?type IN (...))+. A place
      #   also matches on a non-preferred type, which cannot be told apart from
      #   the preferred one (see {.ancestors_query}).
      # * Preferred label only: +?place rdfs:label ?l+. Any label: the place's
      #   +crm:P1_is_identified_by+ Name nodes (+tgn:term/<n>+) each hold their
      #   text in +crm:P190_has_symbolic_content+ (the preferred Name has the
      #   same text as +rdfs:label+; the place's id node is also reachable
      #   this way, which is harmless for text that is not all digits).
      #   Matching an alternate name was confirmed against Getty (Atlanta
      #   within Michigan) but only with the narrow +within+ of a state.
      # * Cost is dominated by the label scan and the descendant path: with
      #   +within+ as large as a whole country it can take tens of seconds, so
      #   pass the narrowest ancestor known (a state rather than the country).
      #   A +VALUES+ list of label spellings in place of the filter was not
      #   faster.
      # * Unordered; several places can share a label, hence the small LIMIT.
      # * +max_depth+ (1 to 5) limits the +within+ walk to that many parent
      #   steps instead of every level below the ancestor. Under a whole
      #   country that is what keeps the search fast: the unbounded walk over
      #   the United States did not finish in 45 seconds even for a state
      #   label, while the states are only one step below it.
      def place_search_query(label:, type_ids:, within: [], preferred_label_only: true, max_depth: nil)
        types = numeric_ids!(type_ids, 'place type id')
        raise ArgumentError, 'at least one place type id is required' if types.empty?

        ancestors = numeric_ids!(within, 'ancestor TGN id')
        lines = [label_pattern(preferred_label_only),
                 '?place crm:P190_has_symbolic_content ?id ;',
                 '       crm:P2_has_type ?type .',
                 *ancestors.map { |a| "?place #{within_path(max_depth)} tgn:#{a} ." },
                 "FILTER(?type IN (#{types.map { |t| "aat:#{t}" }.join(', ')}))",
                 exact_label_filter(:l, label)]
        "#{PREFIXES}SELECT DISTINCT ?id WHERE {\n#{lines.map { |l| "  #{l}\n" }.join}} LIMIT #{SEARCH_ROW_LIMIT}\n"
      end

      def label_pattern(preferred_label_only)
        return '?place rdfs:label ?l .' if preferred_label_only

        '?place crm:P1_is_identified_by ?name . ?name crm:P190_has_symbolic_content ?l .'
      end

      # The property path from a place up to an ancestor: any number of steps,
      # or (for +max_depth+) exactly one up to +max_depth+ steps.
      def within_path(max_depth)
        return 'crm:P89_falls_within+' if max_depth.nil?
        unless max_depth.is_a?(Integer) && max_depth.between?(1, MAX_PATH_DEPTH)
          raise ArgumentError, "max_depth must be an integer from 1 to #{MAX_PATH_DEPTH}"
        end

        paths = (1..max_depth).map { |steps| Array.new(steps, 'crm:P89_falls_within').join('/') }
        max_depth == 1 ? paths.first : "(#{paths.join(' | ')})"
      end

      def numeric_ids!(ids, what)
        Array(ids).map { |id| numeric_id!(id, what) }
      end

      def numeric_id!(value, what)
        text = value.to_s
        raise ArgumentError, "#{what} must be all digits" unless NUMERIC_ID.match?(text)

        text
      end

      private_class_method :label_pattern, :within_path, :numeric_ids!, :numeric_id!
    end
  end
end
