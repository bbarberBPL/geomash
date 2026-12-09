# frozen_string_literal: true

require 'test_helper'

class TextTest < ActiveSupport::TestCase
  # Expected values were generated once from stringex 2.8.6 `String#to_ascii`.
  {
    'Ma’ākel' => "Ma'akel",
    'Hồ Chí Minh' => 'Ho Chi Minh',
    'Baden-Württemberg' => 'Baden-Wurttemberg',
    'Rudolfsheim-Fünfhaus' => 'Rudolfsheim-Funfhaus',
    'Montréal' => 'Montreal',
    'São Paulo' => 'Sao Paulo',
    'Kraków' => 'Krakow',
    'Ærøskøbing' => 'AEroskobing',
    'Straße' => 'Strasse',
    'Zürich' => 'Zurich',
    "Côte d'Ivoire" => "Cote d'Ivoire",
    'Boston' => 'Boston',
    '“Quoted”' => '"Quoted"',
    'ʻOʻahu' => "'O'ahu",
    'Đà Nẵng' => 'Da Nang',
    # Maltese, Sami, Greenlandic, Catalan (stringex 2.8.6 outputs)
    'Ħamrun' => 'Hamrun',
    'Għargħur' => 'Gharghur',
    'Ŧ' => 'T',
    'ŧ' => 't',
    'ĸ' => 'k',
    'Ŋ' => 'ng',
    'ŋ' => 'NG',
    'Ŀ' => 'L',
    'ŀ' => 'l',
    # spacing diacritics
    'Sant´Angelo' => "Sant'Angelo",
    '¨a' => '"a',
    '¯a' => '-a',
    '¸a' => ',a',
    # Arabic romanization half-rings and primes
    'ʿAmmān' => "'Amman",
    'Ṭāʾif' => "Ta'if",
    'ʽa' => "'a",
    'ˈa' => "'a",
    '′' => "'",
    '″' => '"',
    # invisible characters
    "a\u00ADb" => 'ab',
    "a\u200Bb" => 'ab',
    "a\u2060b" => 'ab',
    "a\uFEFFb" => 'ab'
  }.each_with_index do |(sample, expected), index|
    define_method(:"test_ascii_matches_stringex_sample_#{index}") do
      assert_equal expected, Geomash::Text.ascii(sample)
    end
  end

  def test_nil_gives_empty_string
    assert_equal '', Geomash::Text.ascii(nil)
  end

  def test_non_latin_strings_do_not_fold_to_equal_placeholders
    refute_equal Geomash::Text.ascii('北京'), Geomash::Text.ascii('Москва')
    refute_match(/\A\?+\z/, Geomash::Text.ascii('北京'))
  end

  def test_other_characters_are_left_unchanged
    assert_equal '北京', Geomash::Text.ascii('北京')
  end

  def test_middle_dot_after_l_is_dropped
    assert_equal 'Mollerussa', Geomash::Text.ascii('Mol·lerussa')
  end

  def test_decomposed_latin_input_folds
    assert_equal 'Montreal', Geomash::Text.ascii("Montre\u0301al")
    assert_equal 'ex', Geomash::Text.ascii("e\u0078\u0301")
  end

  def test_kana_dakuten_is_preserved
    assert_equal 'ばし', Geomash::Text.ascii('ばし')
    assert_equal 'ぱし', Geomash::Text.ascii('ぱし')
    assert_equal 'はし', Geomash::Text.ascii('はし')
    refute_equal Geomash::Text.ascii('ばし'), Geomash::Text.ascii('はし')
  end

  def test_hangul_round_trips
    assert_equal '서울특별시', Geomash::Text.ascii('서울특별시')
    assert_equal '서울특별시', Geomash::Text.ascii('서울특별시'.unicode_normalize(:nfd))
  end

  def test_thai_and_devanagari_are_unchanged
    assert_equal 'กรุงเทพมหานคร', Geomash::Text.ascii('กรุงเทพมหานคร')
    assert_equal 'ำ', Geomash::Text.ascii('ำ')
    assert_equal 'हिन्दी', Geomash::Text.ascii('हिन्दी')
  end

  def test_greek_accents_are_preserved
    assert_equal 'Αθήνα', Geomash::Text.ascii('Αθήνα')
    assert_equal 'ά', Geomash::Text.ascii("α\u0301")
  end

  def test_zero_width_joiners_are_kept_for_non_latin_text
    assert_equal "می\u200Cخواهم", Geomash::Text.ascii("می\u200Cخواهم")
  end

  def test_result_is_a_new_string
    input = +'Boston'

    refute_same input, Geomash::Text.ascii(input)
  end
end
