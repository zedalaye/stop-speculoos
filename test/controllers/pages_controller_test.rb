require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  test "le manifeste s'affiche en français par défaut" do
    get manifesto_path
    assert_response :success
    assert_select "h1", I18n.t("manifesto.title", locale: :fr)
    assert_select "h3", "Le Constat"
  end

  test "le manifeste s'affiche en anglais selon Accept-Language" do
    get manifesto_path, headers: { "Accept-Language" => "en-US,en;q=0.9" }
    assert_response :success
    assert_select "h1", I18n.t("manifesto.title", locale: :en)
  end

  test "une langue non prise en charge retombe sur le français" do
    get manifesto_path, headers: { "Accept-Language" => "de-DE,de;q=0.9" }
    assert_response :success
    assert_select "h1", I18n.t("manifesto.title", locale: :fr)
  end
end
