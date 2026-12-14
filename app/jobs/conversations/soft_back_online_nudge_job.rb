class Conversations::SoftBackOnlineNudgeJob < ApplicationJob
  queue_as :scheduled_jobs

  # Daily soft “we're back” for pending-human conversations.
  # No-op unless SOFT_BACK_ONLINE_NUDGE_ACCOUNT_ID is configured.
  def perform(dry_run: false)
    Conversations::SoftBackOnlineNudgeService.new(dry_run: dry_run).perform
  end
end
