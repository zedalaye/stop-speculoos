require "test_helper"

class ThemeTest < ActionDispatch::IntegrationTest
  test "les polices sont hébergées ici, avec leur licence" do
    css = Rails.root.join("app/assets/tailwind/application.css").read
    sources = css.scan(/url\("([^"]+)"\)/).flatten
    assert_equal 4, sources.size
    sources.each do |source|
      assert_no_match %r{//}, source
      assert_path_exists Rails.root.join("vendor/assets/fonts", source)
    end
    %w[lilita-one nunito].each do |font|
      assert_match "SIL OPEN FONT LICENSE", Rails.root.join("vendor/assets/fonts/LICENSE-#{font}.txt").read
    end

    get root_path
    assert_no_match(/fonts\.(googleapis|gstatic)/, response.body)
    get ActionController::Base.helpers.asset_path("tailwind.css")
    assert_response :success
    urls = response.body.scan(/url\("?([^")]+\.woff2)"?\)/).flatten
    assert_equal 4, urls.size
    urls.each do |url|
      assert url.start_with?("/assets/"), url
      get url
      assert_response :success
    end
  end

  test "kermesse sur les pages du match, la modération reste sobre" do
    get root_path
    assert_select "body.kermesse"
    get restaurant_path(restaurants(:bistrot))
    assert_select "body.kermesse"

    sign_in_as users(:alice)
    [ account_path, new_account_deletion_path, new_restaurant_visit_path(restaurants(:bistrot)), edit_visit_path(visits(:bistrot_alice)) ].each do |path|
      get path
      assert_select "body.kermesse", { count: 1 }, path
    end
    delete sign_out_path

    sign_in_as users(:diane)
    [ admin_visits_path, admin_restaurants_path, admin_photos_path ].each do |path|
      get path
      assert_select "body.bg-gray-50"
      assert_select "body.kermesse, main .box, main .btn", count: 0
    end
  end

  test "la navigation signale la page affichée" do
    sign_in_as users(:alice)
    get account_path
    assert_select "nav a[aria-current=page]", count: 1
    assert_select "nav a[aria-current=page][href=?]", account_path
  end
end
