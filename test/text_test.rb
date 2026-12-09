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
    'Đà Nẵng' => 'Da Nang'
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

  def test_result_is_a_new_string
    input = +'Boston'

    refute_same input, Geomash::Text.ascii(input)
  end
end
