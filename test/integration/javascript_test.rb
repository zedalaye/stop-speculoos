require "test_helper"
require "open3"

# Les tests JavaScript sans navigateur (test/javascript/*.mjs, Node seul), lancés aussi par minitest :
# la CI les passe ainsi sans changer son workflow. Node est indispensable en CI.
class JavascriptTest < ActiveSupport::TestCase
  test "position GPS des photos, position du navigateur, « Je suis au restaurant » et partage" do
    files = %w[exif_test.mjs position_test.mjs nearby_test.mjs share_test.mjs].map { |name| Rails.root.join("test/javascript", name).to_s }
    unless system("node", "--version", out: File::NULL, err: File::NULL)
      flunk "Node est indispensable en CI" if ENV["CI"]
      skip "Node n'est pas installé"
    end

    output, status = Open3.capture2e("node", "--test", *files)
    assert status.success?, output
    # Reporteur « spec » ou TAP selon la version de Node et le terminal : au moins un test, aucun échec.
    assert_match(/^[ℹ#] pass [1-9]/, output)
    assert_match(/^[ℹ#] fail 0$/, output)
  end
end
