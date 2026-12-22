class Visit < ApplicationRecord
  # La visite est verrouillée avant ses photos, comme par la modération : supprimer un compte
  # pendant qu'un admin retire une photo ne bloque ni l'un ni l'autre. Avant les
  # associations, pour passer avant leurs suppressions.
  before_destroy -> { self.class.lock.find_by(id: id) }

  include Moderatable
  include Reactable

  # Sans auteur : une visite sans compte (guest?), qui n'a que l'équipe choisie dans le formulaire.
  belongs_to :user, optional: true
  belongs_to :restaurant

  # Équipe de l'auteur à la création : ni son changement d'équipe, ni une modification de la
  # visite ne la changent. Vide pour les visites d'avant les équipes. Sans compte : celle
  # choisie pour cette visite.
  enum :team, Scoring::TEAMS.index_by(&:itself), prefix: true, validate: { allow_nil: true }
  attr_readonly :team
  before_validation -> { self.team = user.team }, on: :create, if: :user

  # Jour de la visite, à l'heure de Paris : une seule par compte, restaurant et jour (index
  # unique en base, et one_a_day pour le dire dans le formulaire). Vide pour les anciennes
  # visites de trop un même jour, qui ne rapportent rien.
  DAY_ZONE = "Europe/Paris"
  attr_readonly :visited_on
  before_validation -> { self.visited_on ||= Visit.day_of(created_at || Time.current) }, on: :create

  # Échelle des réponses de soin : la nouvelle pour toute visite créée ou dont les réponses
  # changent (la base garde l'ancienne par défaut, pour l'ancienne version pendant un déploiement).
  attribute :answer_scale, :integer, default: Scoring::ANSWER_SCALE

  # Visite sans compte : la personne cède sa photo et son avis, case cochée à chaque envoi.
  # Rien n'est enregistré de plus : sans compte, personne ne pourra la modifier ni la supprimer.
  attribute :rights_waived, :boolean
  validates :rights_waived, acceptance: { accept: true, allow_nil: false }, on: :create, if: :guest?
  validate :guest_restaurant_published, on: :create, if: :guest?

  # Ce qui accompagnait la boisson.
  enum :accompaniment, %w[speculoos other nothing].index_by(&:itself), prefix: true, validate: true

  # Renvois en modération après un refus, entre deux validations.
  MAX_RESUBMISSIONS = 3

  MAX_PHOTOS = 5
  MAX_PHOTOS_PER_USER = 100
  # Sans compte : une photo, et un nombre borné de visites en attente, tous visiteurs confondus,
  # et par réseau ou site (guest_network, guest_site : empreintes de GuestLimits) pour qu'un
  # seul ne remplisse pas la file.
  MAX_GUEST_PHOTOS = 1
  MAX_PENDING_GUESTS = 50
  MAX_PENDING_GUESTS_PER_NETWORK = 5
  MAX_PENDING_GUESTS_PER_SITE = 10
  # Refusées, elles sont supprimées avec leurs photos après ce délai (PurgeRejectedGuestVisitsJob).
  REJECTED_GUEST_RETENTION = 30.days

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
  # Réponses facultatives, sur l'échelle actuelle ; celles de l'ancienne ne sont plus vérifiées.
  validates *Scoring::QUESTIONS, numericality: { only_integer: true, in: 0...Scoring::ANSWERS.size, message: :invalid_answer }, allow_nil: true,
    if: -> { answer_scale == Scoring::ANSWER_SCALE }
  # « C'était bon et soigné ? » n'est plus demandé ; l'ancienne réponse reste, avec « Autre chose ».
  before_validation -> { self.accompaniment_rating = nil unless accompaniment_other? }

  validate :one_a_day, on: :create, if: :user

  validate :acceptable_photos

  # Un restaurant nouveau, proposé avec la visite, s'enregistre avec elle ou pas du tout.
  validate :new_restaurant_valid, if: -> { restaurant&.new_record? }

  # Signale aux admins une visite modifiée depuis sa validation, jusqu'à leur décision.
  before_save -> { self.revised_after_approval_at = nil }, if: -> { moderated? || rejected? }
  before_save -> { self.resubmissions = 0 }, if: :moderated?
  # Les empreintes du réseau ne servent qu'à compter les visites en attente : effacées dès la modération.
  before_save -> { self.guest_network = self.guest_site = nil }, if: -> { moderated? || rejected? }

  # Une visite validée remplace pour toujours les plus anciennes. Refait quand elle cesse
  # d'être validée ou est supprimée : rien ne revient, même validée par une version de
  # l'application d'avant cette règle.
  # Seulement pour l'avis moyen de la fiche : les points, eux, comptent chaque visite.
  after_save :replace_older_visits, if: -> { user_id && (moderated? || moderated_before_last_save) }
  before_destroy :replace_older_visits, if: -> { user_id && moderated? }, unless: :destroyed_by_association

  scope :recent, -> { order(created_at: :desc) }

  # Visites qui rapportent des points (Scoreboard) : acceptées, avec une équipe, un jour (une
  # par compte, restaurant et jour), au moins une photo, dans un restaurant publié. Une photo
  # retirée par un admin retire les points jusqu'à ce qu'une autre soit validée.
  scope :earning, -> {
    moderated.where.not(team: nil).where.not(visited_on: nil).where(restaurant_id: Restaurant.published.select(:id))
      .where(id: ActiveStorage::Attachment.where(record_type: "Visit", name: "photos").select(:record_id))
  }
  scope :guest, -> { where(user_id: nil) }
  scope :rejected_before, ->(time) { where(rejected_at: ...time) }
  scope :with_account, -> { where.not(user_id: nil) }

  # L'avis moyen de la fiche : pour chaque compte et chaque restaurant cité, sa dernière visite
  # qui rapporte, non remplacée, sur l'échelle actuelle. Ni les visites sans compte, ni
  # l'ancienne échelle.
  def self.latest_reviews(restaurant_ids)
    earning.with_account.where(restaurant_id: restaurant_ids, replaced: false, answer_scale: Scoring::ANSWER_SCALE)
      .select("DISTINCT ON (visits.restaurant_id, visits.user_id) visits.*")
      .order(:restaurant_id, :user_id, created_at: :desc, id: :desc)
  end

  # Ce qui accompagnait la boisson à la dernière visite qui rapporte de chaque restaurant cité,
  # avec ou sans compte : identifiant de restaurant => visite (accompaniment, visited_on).
  def self.latest_biscuits(restaurant_ids)
    earning.where(restaurant_id: restaurant_ids).select("DISTINCT ON (visits.restaurant_id) visits.id, visits.restaurant_id, visits.accompaniment, visits.visited_on")
      .reorder(:restaurant_id, created_at: :desc, id: :desc).index_by(&:restaurant_id)
  end

  def self.day_of(time)
    time.in_time_zone(DAY_ZONE).to_date
  end

  def self.today
    day_of(Time.current)
  end

  # Une visite validée n'est publique que si son restaurant l'est aussi.
  def self.published
    moderated.where(restaurant_id: Restaurant.published.select(:id))
  end

  def published?
    moderated? && restaurant.moderated?
  end

  # Pour les admins : les visites en attente de ces restaurants, avec leur auteur. Identifiant de
  # restaurant => visites, par identifiant.
  def self.pending_by_restaurant(restaurant_ids)
    pending_moderation.where(restaurant_id: restaurant_ids).includes(:user, :restaurant).order(:id).group_by(&:restaurant_id)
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
      [ visit.id, others.reject { |other| visit.user_id && other.user_id == visit.user_id }.sort_by(&:id) ]
    end
  end

  def guest?
    user_id.nil? && user.nil?
  end

  # Points de la visite une fois acceptée, sans la bienvenue (Scoring) ; nil sans équipe.
  def points
    Scoring.visit_points(team:, accompaniment:, guest: guest?, answered: answered_count, comment_length: comment.to_s.length) if team
  end

  # Réponses aux questions de soin, sans « Je préfère ne pas me prononcer ».
  def answered_count
    Scoring::QUESTIONS.count { |question| self[question] }
  end

  # Réponses de l'ancienne échelle : elles ne se lisent pas sur la nouvelle. Le formulaire
  # repart de « Je préfère ne pas me prononcer » ; enregistrées, elles passent à la nouvelle.
  def forget_old_answers
    return if answer_scale == Scoring::ANSWER_SCALE

    Scoring::QUESTIONS.each { |question| self[question] = nil }
    self.answer_scale = Scoring::ANSWER_SCALE
  end

  # Personne ne réagit à sa propre visite.
  def accepts_reaction_from?(user)
    super && user != self.user
  end

  def self.photo_variants
    reflect_on_attachment(:photos).named_variants
  end

  # Enregistre la visite avec ses photos (fichiers reçus), une au moins, et son restaurant
  # s'il est nouveau : tout ensemble, ou rien. Un lieu de Google déjà dans l'app, publié ou en
  # attente, remplace le nouveau restaurant (joined_known_restaurant?).
  def submit(new_photos: [])
    restaurant.user = user if restaurant&.new_record?
    return refuse_without_photo if new_photos.empty?

    submit_with_photos(new_photos)
  rescue ActiveRecord::RecordNotUnique
    # Une autre visite du même jour, enregistrée à l'instant par l'ancienne version de l'application.
    errors.add(:base, :already_today)
    false
  end

  def joined_known_restaurant?
    @joined_known_restaurant.present?
  end

  # Restaurant proposé par l'auteur de la visite, en attente : valider la visite le valide aussi.
  def with_new_restaurant?
    restaurant.status == :pending && by_restaurant_author?
  end

  # Le même compte a ajouté le restaurant et la visite : refuser l'un refuse l'autre, en attente.
  def by_restaurant_author?
    restaurant.user_id.present? && restaurant.user_id == user_id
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
        forget_old_answers if (attributes.keys.map(&:to_sym) & Scoring::QUESTIONS).any?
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

  # Sans compte, la file est bornée pour tous les visiteurs ensemble (verrou de with_guest_lock).
  def submission_refusal
    return :too_many_resubmissions if rejected? && resubmissions >= MAX_RESUBMISSIONS
    return super unless guest?

    self.class.uncached do
      pending = Visit.guest.pending_moderation
      if pending.count >= MAX_PENDING_GUESTS
        :guest_queue_full
      elsif (guest_network && pending.where(guest_network:).count >= MAX_PENDING_GUESTS_PER_NETWORK) ||
          (guest_site && pending.where(guest_site:).count >= MAX_PENDING_GUESTS_PER_SITE)
        :guest_network_queue_full
      end
    end
  end

  # Un seul envoi sans compte à la fois : la limite de la file vaut aussi pour des envois simultanés.
  def self.with_guest_lock(&)
    transaction do
      connection.execute("SELECT pg_advisory_xact_lock(hashtext('visits:guests'))")
      yield
    end
  end

  # Photos qu'une visite peut avoir.
  def max_photos
    guest? ? MAX_GUEST_PHOTOS : MAX_PHOTOS
  end

  # Dans l'ordre d'ajout.
  def ordered_photos
    photos_attachments.select(&:persisted?).sort_by(&:id)
  end

  # Après un déplacement par un admin (VisitMove) : la dernière visite validée du compte dans
  # ce restaurant remplace les plus anciennes, y compris celles qui viennent d'arriver.
  def self.replace_older_after_move(user_ids, restaurant)
    user_ids.uniq.each do |user_id|
      moderated.where(user_id: user_id, restaurant: restaurant).order(created_at: :desc, id: :desc).first&.send(:replace_older_visits)
    end
  end

  private

  def submit_with_photos(new_photos)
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

  # Le lieu de Google est déjà dans l'app : la visite va au restaurant connu s'il est à la
  # position reçue (moins de DUPLICATE_DISTANCE), publié ou en attente, même ajouté par un autre
  # compte (Restaurant#choosable_by? avec le lieu) : une tablée qui ajoute le même lieu n'en
  # fait qu'un restaurant. Ailleurs, le nouveau restaurant est gardé sans l'identifiant, et les
  # admins le verront comme doublon possible.
  def adopt_known_place
    return unless restaurant&.new_record? && restaurant.google_place_id

    known = Restaurant.find_by(google_place_id: restaurant.google_place_id)
    if known&.choosable_by?(user, google_place_id: restaurant.google_place_id) && known.near?(restaurant)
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

  # Le compte, verrouillé, n'a encore aucune visite ce jour-là dans ce restaurant.
  def one_a_day
    return unless restaurant&.persisted?

    errors.add(:base, :already_today) if Visit.where(user_id: user.id, restaurant_id: restaurant.id, visited_on: visited_on).exists?
  end

  # Sans compte, seulement dans un restaurant publié : pas de restaurant nouveau.
  def guest_restaurant_published
    errors.add(:restaurant, :not_published) unless restaurant&.persisted? && restaurant.published?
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

    saved = user ? user.with_lock { save.call(batch.blobs) } : self.class.with_guest_lock { save.call(batch.blobs) }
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
  # d'une autre visite du compte en attente ou validée. Celles de ses visites refusées ne
  # comptent pas : il peut renvoyer sa photo, dans le bon restaurant par exemple. Les photos
  # déjà en place ne sont pas vérifiées. submit et revise verrouillent le compte : deux envois
  # simultanés ne passent pas.
  def refuse_copies(added, kept)
    added, kept = [ added, kept ].map { |photos| photos.map { |photo| photo.blob.checksum } }
    add_photo_error(:repeated) if added.uniq.size < added.size || added.intersect?(kept)
    add_photo_error(:already_used) if other_photos(rejected: false).joins(:blob).exists?(active_storage_blobs: { checksum: added })
  end

  # Photos des autres visites du compte (sans celles des refusées si rejected est faux) ; aucune
  # sans compte.
  def other_photos(rejected: true)
    return ActiveStorage::Attachment.none if guest?

    others = user.visits.where.not(id: id)
    others = others.where(rejected_at: nil) unless rejected
    ActiveStorage::Attachment.where(record_type: "Visit", record_id: others.select(:id))
  end

  # Clé d'erreur si la visite ne peut pas avoir autant de photos.
  def limit_exceeded(count)
    return :too_many if count > max_photos

    :quota if other_photos.count + count > MAX_PHOTOS_PER_USER
  end

  def add_photo_error(key, **details)
    errors.add(:photos, key, count: key == :quota ? MAX_PHOTOS_PER_USER : max_photos, **details)
  end
end
