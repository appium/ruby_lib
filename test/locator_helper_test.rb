# frozen_string_literal: true

# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

require 'minitest/autorun'
require 'minitest/reporters'
require 'nokogiri'
require 'appium_lib'

begin
  Minitest::Reporters.use! [Minitest::Reporters::ProgressReporter.new]
rescue Errno::ENOENT
  # Ignore since Minitest::Reporters::JUnitReporter.new fails in deleting files, sometimes
end

class LocatorHelperTest < Minitest::Test
  Element = Struct.new(:visible) do
    def displayed? = visible
  end

  class Session
    attr_reader :calls
    attr_accessor :matches

    def initialize
      @calls = []
      @matches = []
    end

    def find_element(strategy, selector)
      @calls << [:find_element, strategy, selector]
      @matches.first
    end

    def find_elements(strategy, selector)
      @calls << [:find_elements, strategy, selector]
      @matches
    end
  end

  def build(platform, automation)
    wrapper = Appium::Driver.new({ caps: { platformName: platform, automationName: automation } }, false)
    session = @session = Session.new
    wrapper.core.define_singleton_method(:start_driver) do |**options|
      @http_client = options[:http_client_ops][:http_client]
      @driver = session
    end
    wrapper.define_singleton_method(:appium_server_version) { {} }
    wrapper.start_driver
    wrapper
  end

  def test_uiautomator_find_uses_a_partial_match_without_a_class_or_resource_id
    driver = build('Android', 'UiAutomator2')
    @session.matches = %i[first second]

    assert_equal :first, driver.find('Save')
    assert_equal [[:find_elements, :uiautomator,
                   'new UiSelector().descriptionContains("Save");new UiSelector().textContains("Save");']], @session.calls
  end

  def test_uiautomator_single_and_plural_lookups_when_nothing_matches
    driver = build('Android', 'UiAutomator2')

    assert_empty driver.finds('Save')
    assert_raises(Selenium::WebDriver::Error::NoSuchElementError) { driver.find('Save') }
  end

  def test_uiautomator_texts_exact_keeps_the_class_on_each_resource_id_alternative
    driver = build('Android', 'UiAutomator2')
    @session.matches = %i[first second]

    assert_equal %i[first second], driver.texts_exact('example.app:id/save')
    expected = 'new UiSelector().className("android.widget.TextView").resourceId("example.app:id/save");' \
               'new UiSelector().className("android.widget.TextView").description("example.app:id/save");' \
               'new UiSelector().className("android.widget.TextView").text("example.app:id/save");'
    assert_equal [[:find_elements, :uiautomator, expected]], @session.calls
  end

  def test_espresso_texts_matches_text_or_description_only_within_the_requested_class
    driver = build('Android', 'Espresso')
    driver.texts('save')

    assert_xpath_matches :find_elements, %w[text description]
  end

  def test_espresso_find_exact_matches_a_resource_id_across_classes
    driver = build('Android', 'Espresso')
    driver.find_exact('example.app:id/save')

    assert_xpath_matches :find_element, %w[id]
  end

  def test_xcuitest_button_uses_a_grouped_case_insensitive_predicate_and_skips_hidden_matches
    driver = build('iOS', 'XCUITest')
    visible = Element.new(true)
    @session.matches = [Element.new(false), visible, Element.new(true)]

    assert_same visible, driver.button('Save')
    expected = 'type == "XCUIElementTypeButton" && ' \
               '(name contains[c] "Save" || label contains[c] "Save" || value contains[c] "Save")'
    assert_equal [[:find_elements, :predicate, expected]], @session.calls
  end

  def test_xcuitest_finds_exact_returns_all_visible_matches_without_a_type_constraint
    driver = build('iOS', 'XCUITest')
    first = Element.new(true)
    last = Element.new(true)
    @session.matches = [first, Element.new(false), last]

    matches = driver.finds_exact('Done')
    assert_equal 2, matches.size
    assert_same first, matches.first
    assert_same last, matches.last
    expected = 'name == "Done" || label == "Done" || value == "Done"'
    assert_equal [[:find_elements, :predicate, expected]], @session.calls
  end

  def test_xcuitest_single_and_plural_lookups_when_all_matches_are_hidden
    driver = build('iOS', 'XCUITest')
    @session.matches = [Element.new(false)]

    assert_empty driver.buttons_exact('Done')
    assert_raises(Selenium::WebDriver::Error::NoSuchElementError) { driver.button_exact('Done') }
  end

  private

  def assert_xpath_matches(method, expected)
    assert_equal 1, @session.calls.size
    actual_method, strategy, xpath = @session.calls.first
    assert_equal method, actual_method
    assert_equal :xpath, strategy

    source = Nokogiri::XML(<<~XML)
      <hierarchy>
        <android.widget.TextView key="text" text="Save as"/>
        <android.widget.TextView key="description" content-desc="AutoSAVE"/>
        <android.widget.Button key="id" text="Save" resource-id="example.app:id/save"/>
        <android.widget.TextView key="unrelated" resource-id="example.app:id/save_as"/>
      </hierarchy>
    XML
    actual = source.xpath(xpath).map { |node| node['key'] }
    assert_equal expected, actual
  end
end
