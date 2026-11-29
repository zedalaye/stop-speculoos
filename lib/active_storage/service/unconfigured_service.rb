require "active_storage/service"

module ActiveStorage
  # Remplace S3 en production tant qu'il manque une variable : l'application démarre, et
  # chaque accès à un fichier échoue en nommant les variables manquantes.
  class Service::UnconfiguredService < Service
    class NotConfigured < ActiveStorage::Error; end

    def self.missing_env
      Rails.configuration.x.photo_storage_env.select { |name| ENV[name].blank? }
    end

    def initialize(**)
    end

    %i[upload download download_chunk delete delete_prefixed exist?].each do |operation|
      define_method(operation) do |*, **|
        raise NotConfigured,
          "Stockage des photos impossible : #{self.class.missing_env.join(', ')} absente(s). À définir dans Hatchbox (voir DEVELOPMENT.md, section Photos)."
      end
    end
  end
end
