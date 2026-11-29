class Visit < ApplicationRecord
  include Moderatable
  include Reactable

  belongs_to :user
  belongs_to :restaurant

  # Équipe de l'auteur à la création : ni son changement d'équipe, ni une modification de la
  # visite ne la changent. Vide pour les visites d'avant les équipes.
  enum :team, Scoring::TEAMS.index_by(&:itself), prefix: true, validate: { allow_nil: true }
  attr_readonly :team
  before_validation -> { self.team = user&.team }, on: :create

  # Ce qui accompagnait la boisson.
  enum :accompaniment, %w[speculoos other nothing].index_by(&:itself), prefix: true, validate: true

  # Renvois en modération après un refus, entre deux validations.
  MAX_RESUBMISSIONS = 3

  MAX_PHOTOS = 5
  MAX_PHOTOS_PER_USER = 100

  # Uniquement des images réencodées par PhotoFile (voir PhotoBatch). Les fichiers sont
  # supprimés par PurgePhotoJob (config/initializers/photo_purge.rb).
  has_many_attached :photos, dependent: false do |attachable|
    variant_options = { format: :webp, saver: { strip: true, quality: 80 } }
    attachable.variant :thumb, resize_to_limit: [ 400, 400 ], **variant_options
    attachable.variant :medium, resize_to_limit: [ 1200, 1200 ], **variant_options
  end

  # Les formulaires envoient des fins de ligne CRLF, que la limite compterait double.
  normalizes :comment, with: ->(comment) { comment.gsub("\r\n", "\n").strip.presence }

  validates :comment, length: { maximum: 1000 }, allow_blank: true

  validates :team, presence: true, on: :create
  validates :accompaniment_rating, *Scoring::QUESTIONS, numericality: { only_integer: true, in: 0...Scoring::ANSWERS.size, message: :invalid_answer }, allow_nil: true
  before_validation -> { self.accompaniment_rating = nil unless accompaniment_other? }
  # Vérifié quand les réponses changent : une visite d'avant les notes reste modérable, et
  # son commentaire modifiable.
  validate :enough_answers, :accompaniment_rated, if: -> { new_record? || rating_changed? }

  validate :acceptable_photos

  # Signale aux admins une visite modifiée depuis sa validation, jusqu'à leur décision.
  before_save -> { self.revised_after_approval_at = nil }, if: -> { moderated? || rejected? }
  before_save -> { self.resubmissions = 0 }, if: :moderated?

  scope :recent, -> { order(created_at: :desc) }

  # Visites qui comptent dans les notes : validées, notées et avec au moins une photo.
  scope :counted, -> {
    answers = Arel::Nodes::NamedFunction.new("num_nonnulls", Scoring::QUESTIONS.map { |question| arel_table[question] })
    moderated.where.not(team: nil).where(answers.gteq(Scoring::MIN_ANSWERS))
      .where("visits.accompaniment <> 'other' OR visits.accompaniment_rating IS NOT NULL")
      .where(id: ActiveStorage::Attachment.where(record_type: "Visit", name: "photos").select(:record_id))
  }

  # Celles des notes, dans les restaurants cités : pour chaque personne et chaque
  # restaurant, la dernière créée qui compte, toutes équipes confondues.
  def self.latest_counted(restaurant_ids)
    counted.where(restaurant_id: restaurant_ids).select("DISTINCT ON (visits.restaurant_id, visits.user_id) visits.*")
      .order(:restaurant_id, :user_id, created_at: :desc, id: :desc)
  end

  # Une visite validée n'est publique que si son restaurant l'est aussi.
  def self.published
    moderated.where(restaurant_id: Restaurant.published.select(:id))
  end

  def published?
    moderated? && restaurant.moderated?
  end

  # Note sur Scoring::SCALE, non arrondie ; nil sans équipe ou sans assez de réponses.
  def score
    answers = Scoring::QUESTIONS.map { |question| self[question] }
    return if team.nil? || answers.compact.size < Scoring::MIN_ANSWERS || (accompaniment_other? && accompaniment_rating.nil?)

    Scoring.score(team:, accompaniment:, accompaniment_rating:, answers:)
  end

  # Personne ne réagit à sa propre visite.
  def accepts_reaction_from?(user)
    super && user != self.user
  end

  def self.photo_variants
    reflect_on_attachment(:photos).named_variants
  end

  # Enregistre la visite avec ses photos (fichiers reçus), une au moins.
  def submit(new_photos: [])
    return refuse_without_photo if new_photos.empty?
    return false if invalid?

    with_stored(new_photos) do |blobs|
      refusal = submission_refusal
      next refuse_submission(refusal) if refusal

      self.photos = blobs
      save
    end
  end

  # Modification par l'auteur : tout changement, photos comprises, renvoie la visite en
  # modération. Les photos non citées dans removed_photo_ids sont gardées ; il doit en rester
  # une. Le verrou évite qu'une validation simultanée publie un contenu jamais relu.
  def revise(attributes, new_photos: [], removed_photo_ids: [])
    removed_ids = removed_photo_ids.map(&:to_s)
    kept = ->(photos) { photos.reject { |photo| removed_ids.include?(photo.id.to_s) } }

    revised = with_stored(new_photos, kept: kept.(photos_attachments).size) do |blobs|
      with_lock do
        assign_attributes(attributes)
        remaining = kept.(photos_attachments)
        next refuse_without_photo if remaining.empty? && blobs.empty?

        photos_changed = blobs.any? || remaining.size < photos_attachments.size
        if changed? || photos_changed
          refusal = submission_refusal
          next refuse_submission(refusal) if refusal

          self.photos = remaining.map(&:blob) + blobs if photos_changed
          self.revised_after_approval_at = Time.current if moderated?
          self.resubmissions += 1 if rejected?
          assign_attributes(moderated: false, rejected_at: nil)
        end
        save
      end
    end
    assign_attributes(attributes) unless revised # pour réafficher la saisie
    revised
  end

  def submission_refusal
    rejected? && resubmissions >= MAX_RESUBMISSIONS ? :too_many_resubmissions : super
  end

  # Dans l'ordre d'ajout.
  def ordered_photos
    photos_attachments.select(&:persisted?).sort_by(&:id)
  end

  private

  def rating_changed?
    (Scoring::QUESTIONS + %i[accompaniment accompaniment_rating]).any? { |attribute| attribute_changed?(attribute) }
  end

  def enough_answers
    errors.add(:base, :too_few_answers, count: Scoring::MIN_ANSWERS) if Scoring::QUESTIONS.count { |question| self[question] } < Scoring::MIN_ANSWERS
  end

  def accompaniment_rated
    errors.add(:base, :accompaniment_not_rated) if accompaniment_other? && accompaniment_rating.nil?
  end

  def refuse_submission(key, count: key == :too_many_resubmissions ? MAX_RESUBMISSIONS : MAX_PENDING)
    super
  end

  # Avec les autres erreurs, pour tout dire en une fois.
  def refuse_without_photo
    validate
    errors.add(:base, :photo_missing)
    false
  end

  # Stocke les photos, hors transaction, puis rend la main pour enregistrer la visite. Si
  # elle ne l'est pas, les photos sont supprimées. Les limites sont vérifiées avant ce
  # travail, puis à l'enregistrement, le compte étant toujours verrouillé.
  def with_stored(files, kept: 0, &save)
    batch = PhotoBatch.new(files)
    refusal = submission_refusal if files.any?
    return refuse_submission(refusal) if refusal

    error = (limit_exceeded(kept + files.size) if files.any?) || batch.store
    if error
      add_photo_error(error)
      return false
    end

    saved = user.with_lock { save.call(batch.blobs) }
  ensure
    batch.discard unless saved
  end

  def acceptable_photos
    change = attachment_changes["photos"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateMany)

    error = limit_exceeded(change.attachments.size) if change.attachments.any?(&:new_record?)
    add_photo_error(error) if error
    add_photo_error(:invalid_image) unless change.blobs.all? { |blob| PhotoBatch.sanitized?(blob) }
  end

  # Clé d'erreur si la visite ne peut pas avoir autant de photos.
  def limit_exceeded(count)
    return :too_many if count > MAX_PHOTOS

    others = ActiveStorage::Attachment.where(record_type: "Visit", record_id: user.visits.where.not(id: id).select(:id)).count
    :quota if others + count > MAX_PHOTOS_PER_USER
  end

  def add_photo_error(key)
    errors.add(:photos, key, count: key == :quota ? MAX_PHOTOS_PER_USER : MAX_PHOTOS)
  end
end
