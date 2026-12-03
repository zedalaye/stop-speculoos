class Visit < ApplicationRecord
  # La visite est verrouillée avant ses photos, comme par la modération : supprimer un compte
  # pendant qu'un admin retire une photo ne bloque ni l'un ni l'autre. Avant les
  # associations, pour passer avant leurs suppressions.
  before_destroy -> { self.class.lock.find_by(id: id) }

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

  # Un restaurant nouveau, proposé avec la visite, s'enregistre avec elle ou pas du tout.
  validate :new_restaurant_valid, if: -> { restaurant&.new_record? }

  # Signale aux admins une visite modifiée depuis sa validation, jusqu'à leur décision.
  before_save -> { self.revised_after_approval_at = nil }, if: -> { moderated? || rejected? }
  before_save -> { self.resubmissions = 0 }, if: :moderated?

  # Une visite validée remplace pour toujours les plus anciennes. Refait quand elle cesse
  # d'être validée ou est supprimée : rien ne revient, même validée par une version de
  # l'application d'avant cette règle.
  after_save :replace_older_visits, if: -> { moderated? || moderated_before_last_save }
  before_destroy :replace_older_visits, if: :moderated?, unless: :destroyed_by_association

  scope :recent, -> { order(created_at: :desc) }

  # Visites qui comptent dans les notes : validées, non remplacées, notées et avec au moins
  # une photo.
  scope :counted, -> {
    answers = Arel::Nodes::NamedFunction.new("num_nonnulls", Scoring::QUESTIONS.map { |question| arel_table[question] })
    moderated.where(replaced: false).where.not(team: nil).where(answers.gteq(Scoring::MIN_ANSWERS))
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

  # Pour les admins seulement : visites d'autres comptes qui ont une photo identique (même
  # empreinte), quel que soit leur état. Identifiant de visite => ces visites. Deux requêtes
  # et leurs associations, quel que soit le nombre de photos.
  def self.sharing_photos(visits)
    checksums = visits.to_h { |visit| [ visit.id, visit.photos_attachments.map { |photo| photo.blob.checksum } ] }
    copies = ActiveStorage::Attachment.where(record_type: "Visit", name: "photos").joins(:blob)
      .where(active_storage_blobs: { checksum: checksums.values.flatten.uniq })
      .pluck("active_storage_blobs.checksum", :record_id).group_by(&:first).transform_values { |rows| rows.map(&:last) }
    found = where(id: copies.values.select(&:many?).flatten.uniq).includes(:user, :restaurant).index_by(&:id)

    visits.to_h do |visit|
      others = found.values_at(*copies.values_at(*checksums[visit.id]).flatten.uniq).compact
      [ visit.id, others.reject { |other| other.user_id == visit.user_id }.sort_by(&:id) ]
    end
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

  # Enregistre la visite avec ses photos (fichiers reçus), une au moins, et son restaurant
  # s'il est nouveau : tout ensemble, ou rien. Un lieu de Google déjà dans l'app que le compte
  # peut choisir remplace le nouveau restaurant (joined_known_restaurant?).
  def submit(new_photos: [])
    restaurant.user = user if restaurant&.new_record?
    return refuse_without_photo if new_photos.empty?

    adopt_known_place
    return false if invalid?

    with_stored(new_photos) do |blobs|
      adopt_known_place
      refusal = submission_refusal
      next refuse_submission(refusal) if refusal

      self.photos = blobs
      save_with_restaurant
    end
  end

  def joined_known_restaurant?
    @joined_known_restaurant.present?
  end

  # Restaurant proposé par l'auteur de la visite, en attente : valider la visite le valide aussi.
  def with_new_restaurant?
    restaurant.status == :pending && restaurant.user_id.present? && restaurant.user_id == user_id
  end

  # Avec un restaurant nouveau, la visite prend deux places dans la file.
  def pending_slots
    new_record? && restaurant&.new_record? ? 2 : 1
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

  # Le lieu de Google est déjà dans l'app : la visite va au restaurant connu s'il peut le
  # choisir et s'il est à la position reçue (moins de DUPLICATE_DISTANCE). Sinon (en attente
  # d'un autre compte, ou ailleurs), rien n'en est dit : le nouveau restaurant est gardé sans
  # l'identifiant, et les admins le verront comme doublon possible.
  def adopt_known_place
    return unless restaurant&.new_record? && restaurant.google_place_id

    known = Restaurant.find_by(google_place_id: restaurant.google_place_id)
    if known&.choosable_by?(user) && known.near?(restaurant)
      self.restaurant = known
      @joined_known_restaurant = true
    elsif known
      restaurant.google_place_id = nil
    end
  end

  # Dans la transaction du verrou du compte : le restaurant, puis la visite, ou aucun des deux.
  def save_with_restaurant
    return save unless restaurant.new_record?

    saved = self.class.transaction(requires_new: true) do
      (save_new_restaurant && save) or raise ActiveRecord::Rollback
    end
    saved || false
  end

  # Le même lieu, ajouté au même instant par un autre compte : gardé sans l'identifiant.
  def save_new_restaurant
    Restaurant.transaction(requires_new: true) { restaurant.save }
  rescue ActiveRecord::RecordNotUnique
    restaurant.google_place_id = nil
    restaurant.save
  end

  def new_restaurant_valid
    return if restaurant.valid?

    restaurant.errors.each { |error| errors.add(:base, error.full_message) }
  end

  # Celles de la même personne dans le même restaurant, quel que soit leur état : une plus
  # ancienne validée ensuite ne compte pas. Sans changer updated_at, donc sans gêner leur
  # modération. Verrouillées de la plus récente à la plus ancienne : des validations
  # simultanées s'attendent toujours dans le même ordre.
  def replace_older_visits
    older = Visit.where(user_id: user_id, restaurant_id: restaurant_id, replaced: false)
      .where("(visits.created_at, visits.id) < (?, ?)", created_at, id)
    Visit.where(id: older.order(created_at: :desc, id: :desc).lock.ids).update_all(replaced: true)
  end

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
      add_photo_error(error, **batch.details)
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
    refuse_copies(*change.attachments.partition(&:new_record?))
  end

  # Une photo ajoutée n'est la copie exacte ni d'une autre photo de la visite, ni d'une photo
  # d'une autre visite du compte, quel que soit son état. Les photos déjà en place ne sont pas
  # vérifiées. submit et revise verrouillent le compte : deux envois simultanés ne passent pas.
  def refuse_copies(added, kept)
    added, kept = [ added, kept ].map { |photos| photos.map { |photo| photo.blob.checksum } }
    add_photo_error(:repeated) if added.uniq.size < added.size || added.intersect?(kept)
    add_photo_error(:already_used) if other_photos.joins(:blob).exists?(active_storage_blobs: { checksum: added })
  end

  # Photos des autres visites du compte.
  def other_photos
    ActiveStorage::Attachment.where(record_type: "Visit", record_id: user.visits.where.not(id: id).select(:id))
  end

  # Clé d'erreur si la visite ne peut pas avoir autant de photos.
  def limit_exceeded(count)
    return :too_many if count > MAX_PHOTOS

    :quota if other_photos.count + count > MAX_PHOTOS_PER_USER
  end

  def add_photo_error(key, **details)
    errors.add(:photos, key, count: key == :quota ? MAX_PHOTOS_PER_USER : MAX_PHOTOS, **details)
  end
end
