# Every night (config/recurring.yml) does what "Sincronizar tudo" does, for every
# account with teams or players that came from the FPB. A failure in one account
# is logged and does not stop the others.
class FpbSyncJob < ApplicationJob
  queue_as :default

  def perform(client: Fpb::Client.new)
    accounts.find_each do |account|
      result = Fpb::Importer.new(account, client:).sync
      Rails.logger.info("[FpbSyncJob] account #{account.id}: #{result}")
    rescue StandardError => e
      Rails.logger.error("[FpbSyncJob] account #{account.id} failed: #{e.class}: #{e.message}")
    end
  end

  private

  def accounts
    Account.where(id: Team.where.not(fpb_code: nil).select(:account_id))
      .or(Account.where(id: Player.where.not(fpb_license: nil).select(:account_id)))
  end
end
