class Conversations::SoftBackOnlineNudgeService
  # Soft “we're back” ping for conversations still awaiting a human reply.
  # Does NOT snooze, assign, or ask the customer to restate the problem.
  #
  # Enabled only when SOFT_BACK_ONLINE_NUDGE_ACCOUNT_ID is set (GS: 1).
  DEFAULT_MESSAGE = <<~MSG.strip.freeze
    Olá! Estamos de volta ao nosso horário de atendimento e disponíveis para atender você.

    Pode nos responder por aqui para que possamos dar continuidade ao seu atendimento.

    Nossa equipe está à disposição para acompanhar sua solicitação e ajudar no que for necessário.

    Aguardamos seu retorno!
  MSG

  CAMPAIGN_MARKER = 'gs_soft_back_online'
  CONTENT_MARKER = 'Estamos de volta ao nosso horário de atendimento'
  DEFAULT_INBOX_IDS = [41, 42, 43, 53].freeze
  DEFAULT_TIMEZONE = 'America/Sao_Paulo'
  DEFAULT_SHIFT_OPEN_HOUR = 11
  # 48h keeps the first-wave cohort near the manual ~11h ritual size (~50–90/day).
  DEFAULT_ACTIVITY_LOOKBACK = 2.days
  DEDUPE_WINDOW = 20.hours

  def initialize(account_id: nil, inbox_ids: nil, dry_run: false, activity_lookback: nil)
    raw_account = account_id.presence || ENV['SOFT_BACK_ONLINE_NUDGE_ACCOUNT_ID'].presence
    @account_id = raw_account&.to_i
    @account_id = nil if @account_id.nil? || @account_id.zero?
    @inbox_ids = Array(inbox_ids.presence || parse_inbox_ids || DEFAULT_INBOX_IDS).map(&:to_i)
    @dry_run = dry_run
    @activity_lookback = activity_lookback || DEFAULT_ACTIVITY_LOOKBACK
  end

  def perform
    return empty_result(reason: 'account_id_missing') if @account_id.blank?

    account = Account.find_by(id: @account_id)
    return empty_result(reason: 'account_not_found') unless account

    scope = eligible_conversations(account)
    ids = scope.pluck(:id)
    result = {
      account_id: account.id,
      inbox_ids: @inbox_ids,
      eligible: ids.size,
      conversation_ids: ids,
      dry_run: @dry_run,
      sent: 0,
      skipped_cannot_reply: 0,
      errors: 0
    }

    return result if @dry_run || ids.empty?

    scope.find_each do |conversation|
      send_nudge!(conversation, result)
    end

    Rails.logger.info(
      "[SoftBackOnlineNudge] account=#{account.id} eligible=#{result[:eligible]} " \
      "sent=#{result[:sent]} skipped_cannot_reply=#{result[:skipped_cannot_reply]} errors=#{result[:errors]}"
    )
    result
  end

  private

  def eligible_conversations(account)
    shift_open = shift_open_at
    account.conversations
           .where(inbox_id: @inbox_ids, status: %i[open snoozed])
           .where.not(waiting_since: nil)
           .where(waiting_since: ...shift_open)
           .where(last_activity_at: activity_lookback_since..)
           .where.not(id: recently_nudged_conversation_ids(account))
  end

  def send_nudge!(conversation, result)
    unless conversation.can_reply?
      result[:skipped_cannot_reply] += 1
      return
    end

    message = conversation.messages.build(
      account_id: conversation.account_id,
      inbox_id: conversation.inbox_id,
      message_type: :outgoing,
      private: false,
      content: message_body,
      additional_attributes: {
        'soft_back_online_nudge' => true,
        'campaign_id' => CAMPAIGN_MARKER
      }
    )
    # campaign_id keeps this out of human_response? / first_reply / waiting_since clear.
    message.save!
    result[:sent] += 1
  rescue StandardError => e
    result[:errors] += 1
    Rails.logger.error(
      "[SoftBackOnlineNudge] conversation=#{conversation.display_id} error=#{e.class}: #{e.message}"
    )
  end

  def recently_nudged_conversation_ids(account)
    Message.where(account_id: account.id, message_type: :outgoing, private: false)
           .where(created_at: DEDUPE_WINDOW.ago..)
           .where(
             "additional_attributes->>'campaign_id' = :marker OR content ILIKE :content",
             marker: CAMPAIGN_MARKER,
             content: "%#{CONTENT_MARKER}%"
           )
           .unscope(:order)
           .distinct
           .pluck(:conversation_id)
  end

  def shift_open_at
    tz = ActiveSupport::TimeZone[ENV.fetch('SOFT_BACK_ONLINE_NUDGE_TIMEZONE', DEFAULT_TIMEZONE)]
    hour = ENV.fetch('SOFT_BACK_ONLINE_NUDGE_SHIFT_OPEN_HOUR', DEFAULT_SHIFT_OPEN_HOUR).to_i
    tz.now.beginning_of_day + hour.hours
  end

  def activity_lookback_since
    shift_open_at - @activity_lookback
  end

  def message_body
    ENV['SOFT_BACK_ONLINE_NUDGE_MESSAGE'].presence || DEFAULT_MESSAGE
  end

  def parse_inbox_ids
    raw = ENV['SOFT_BACK_ONLINE_NUDGE_INBOX_IDS'].presence
    return if raw.blank?

    raw.split(',').map(&:strip).reject(&:blank?)
  end

  def empty_result(reason:)
    {
      account_id: @account_id,
      inbox_ids: @inbox_ids,
      eligible: 0,
      conversation_ids: [],
      dry_run: @dry_run,
      sent: 0,
      skipped_cannot_reply: 0,
      errors: 0,
      reason: reason
    }
  end
end
