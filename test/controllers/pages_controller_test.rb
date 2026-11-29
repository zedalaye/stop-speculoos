require "test_helper"

class PagesControllerTest < ActionDispatch::IntegrationTest
  test "le manifeste s'affiche en français par défaut, en kermesse, avec le texte complet" do
    get manifesto_path
    assert_response :success
    assert_select "body.kermesse article.box"
    assert_select "h1", "Un p’tit café\u00a0?"
    assert_select "article header p", "Le match de la fin de repas."
    assert_select "article > p", "Un bon repas se termine souvent par une tasse. C'est là qu'on voit si la maison aime ce qu'elle fait."
    {
      look: [ "Ce qu'on regarde", "l'envie du patron ou de la patronne, l'équipe, l'accueil, les petits soins, la boisson et ce qui l'accompagne." ],
      teams: [ "Deux équipes", "Stop veut être surprise. Love veut son speculoos. Les deux ont raison, et aucune ne gagne contre un restaurant." ],
      promise: [ "Notre promesse", "on met en avant ce qui est bien fait. On ne retire d'étoile à personne, on ne note pas sans photo et on ne vise personne." ],
      restaurants: [ "Aux restaurants", "une madeleine maison, un speculoos choisi, un café servi avec le sourire\u00a0: tout peut faire gagner un match." ]
    }.each do |point, (title, text)|
      assert_select "#manifesto-#{point}", "#{title}\u00a0: #{text}"
      assert_select "#manifesto-#{point} strong", title
    end
    assert_select "#manifesto-no-hot-drink h2", "Et si tu ne prends pas de boisson chaude\u00a0?"
    assert_select "#manifesto-no-hot-drink p", "Ce match n'est pas le tien, et on t'aime quand même."
    assert_select "main a.btn[href=?]", sign_up_path
  end

  test "le manifeste s'affiche en anglais selon Accept-Language" do
    get manifesto_path, headers: { "Accept-Language" => "en-US,en;q=0.9" }
    assert_response :success
    assert_select "h1", "Un p’tit café\u00a0?"
    assert_select "article header p", "The end-of-meal match."
    assert_select "#manifesto-promise strong", "Our promise"
    assert_select "#manifesto-no-hot-drink h2", "What if you don't have a hot drink?"
    assert_no_match(/translation[ _]missing/i, response.body)
  end

  test "une langue non prise en charge retombe sur le français" do
    get manifesto_path, headers: { "Accept-Language" => "de-DE,de;q=0.9" }
    assert_response :success
    assert_select "article header p", I18n.t("app.tagline", locale: :fr)
  end

  test "connecté, le manifeste renvoie à l'accueil" do
    sign_in_as users(:alice)
    get manifesto_path
    assert_select "main a.btn[href=?]", root_path
    assert_select "main a[href=?]", sign_up_path, count: 0
  end
end
