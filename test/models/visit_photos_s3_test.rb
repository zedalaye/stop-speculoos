require "test_helper"
require "active_storage/service/s3_service"

# Parcours complet d'une photo sur le service S3, dont le client est remplacé par des
# réponses en mémoire (stub_responses) : aucune connexion.
class VisitPhotosS3Test < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    require_vips
    @objects = {}
    @s3 = ActiveStorage::Service::S3Service.new(
      bucket: "bucket-factice", region: "eu-north-1", access_key_id: "cle-factice", secret_access_key: "secret-factice", stub_responses: true
    )
    @s3.name = :test
    stub_objects(@s3.client.client)
  end

  test "ajout, lecture, retrait d'une photo puis suppression de la visite" do
    visit = Visit.new(user: users(:alice), restaurant: restaurants(:nouveau), has_speculoos: false)
    on_s3 do
      assert visit.submit(new_photos: [ upload(phone_jpeg, "a.jpg"), upload ]), visit.errors.full_messages.to_sentence
      assert_equal 6, @objects.size
      @objects.each_value { |bytes| assert_no_match(/exif|gps|secret/i, bytes) }
      assert_operator visit.ordered_photos.first.variant(:thumb).processed.download, :start_with?, "RIFF"

      assert visit.reload.revise({}, removed_photo_ids: [ visit.ordered_photos.first.id ])
      assert_equal 3, @objects.size
      visit.reload.destroy!
      assert_empty @objects
      assert_empty ActiveStorage::Blob.all
    end
  end

  test "rien n'est public, et seules les opérations permises par la clé sont utilisées" do
    visit = visits(:petit_cafe_alice)
    on_s3 do
      add_photos(visit)
      visit.destroy!
    end
    requests = @s3.client.client.api_requests
    assert_equal %i[delete_object get_object head_object list_objects_v2 put_object], requests.map { |request| request[:operation_name] }.uniq.sort
    requests.select { |request| request[:operation_name] == :put_object }.each { |request| assert_nil request[:params][:acl] }
  end

  test "suppression refusée par S3 : reprise plus tard" do
    visit = visits(:petit_cafe_alice)
    on_s3 { add_photos(visit) }
    visit.destroy!
    @s3.client.client.stub_responses(:delete_object, "ServiceUnavailable")
    with_method(ActiveStorage::Blob, :service, s3) { perform_enqueued_jobs(only: PurgePhotoJob, at: Time.current) }
    assert_equal 3, @objects.size

    stub_objects(@s3.client.client)
    clear_enqueued_jobs
    travel 2.days
    on_s3 { PurgeOrphanPhotosJob.perform_later }
    assert_empty @objects
    assert_empty ActiveStorage::Blob.all
  end

  private

  def s3
    service = @s3
    -> { service }
  end

  def on_s3(&block)
    with_method(ActiveStorage::Blob, :service, s3) { perform_enqueued_jobs(&block) }
  end

  def stub_objects(client)
    objects = @objects
    client.stub_responses(:put_object, ->(context) { objects[context.params[:key]] = context.params[:body].read.b; {} })
    client.stub_responses(:delete_object, ->(context) { objects.delete(context.params[:key]); {} })
    client.stub_responses(:head_object, ->(context) { { content_length: objects.fetch(context.params[:key]).bytesize } })
    client.stub_responses(:get_object, ->(context) { { body: objects.fetch(context.params[:key]) } })
    client.stub_responses(:list_objects_v2, ->(context) {
      { contents: objects.keys.select { |key| key.start_with?(context.params[:prefix]) }.map { |key| { key: key } }, is_truncated: false }
    })
  end
end
