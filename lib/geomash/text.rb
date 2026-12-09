# frozen_string_literal: true

module Geomash
  # Text helpers used when comparing place names.
  module Text
    # Characters that Unicode NFKD does not decompose into a base letter plus
    # combining marks, mapped to their ASCII spelling.
    FOLD_TABLE = {
      'ß' => 'ss', 'ẞ' => 'SS',
      'Æ' => 'AE', 'æ' => 'ae',
      'Ø' => 'O', 'ø' => 'o',
      'Đ' => 'D', 'đ' => 'd',
      'Ð' => 'D', 'ð' => 'd',
      'Ł' => 'L', 'ł' => 'l',
      'Œ' => 'OE', 'œ' => 'oe',
      'Þ' => 'Th', 'þ' => 'th',
      'ı' => 'i',
      '‘' => "'", '’' => "'", '‚' => "'", '‛' => "'", 'ʻ' => "'", 'ʼ' => "'", 'ʹ' => "'",
      '“' => '"', '”' => '"', '„' => '"', '‟' => '"',
      '‐' => '-', '‑' => '-', '‒' => '-', '–' => '-', '—' => '-', '―' => '-',
      '…' => '...'
    }.freeze

    FOLD_PATTERN = Regexp.union(FOLD_TABLE.keys).freeze

    # Folds accents and typographic punctuation to ASCII. Characters with no
    # ASCII equivalent (for example CJK) are left unchanged, never replaced by
    # a placeholder. nil gives "".
    def self.ascii(string)
      string.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, '').gsub(FOLD_PATTERN, FOLD_TABLE)
    end
  end
end
