# Efface chaque jour (config/recurring.yml) les jobs en échec depuis RETENTION. Les jobs en
# attente ne sont pas touchés, ni ceux qui vont réessayer : Solid Queue ne les compte en
# échec qu'une fois les essais épuisés. Les jobs terminés ont leur propre tâche.
class PurgeFailedJobsJob < ApplicationJob
  RETENTION = 30.days # depuis l'échec

  def perform
    count = 0
    SolidQueue::FailedExecution.where(created_at: ...RETENTION.ago).find_each do |failure|
      failure.discard # supprime le job avec son échec
      count += 1
    end
    Rails.logger.info("[jobs] #{count} job(s) en échec effacé(s)")
  end
end
