class Captain::SilenceHandoffJob < ApplicationJob
  # If Leo leaves a pending conversation unanswered, hand it to humans.
  queue_as :high

  LABEL = 'leo-fallback'
  THRESHOLD = 2.minutes
  HANDOFF_CONTENT = 'Um momento, por favor! Já estou encaminhando seu atendimento para a nossa equipe te ajudar por aqui. 😊'

  def perform(account_id = nil)
    scope = account_id.present? ? Account.where(id: account_id) : Account.all
    scope.find_each { |account| process_account(account) }
  end

  private

  def process_account(account)
    ensure_label!(account)

    cutoff = THRESHOLD.ago
    handed = 0

    account.conversations.pending.where('waiting_since < ?', cutoff).find_each do |conversation|
      next if conversation.inbox.captain_assistant.blank?

      last = conversation.messages.where(private: false).where.not(message_type: :activity)
                         .reorder(created_at: :desc, id: :desc).first
      next unless last&.incoming?

      handoff!(conversation)
      handed += 1
    end

    Rails.logger.info("[CAPTAIN][SilenceHandoff] account=#{account.id} handed=#{handed}")
  end

  def ensure_label!(account)
    Label.find_or_create_by!(account_id: account.id, title: LABEL) do |label|
      label.color = '#F59E0B'
      label.description = 'Leo sem resposta — fallback humano'
      label.show_on_sidebar = true
    end
  end

  def handoff!(conversation)
    assistant = conversation.inbox.captain_assistant
    Current.executed_by = assistant

    unless recent_handoff_message?(conversation, assistant)
      # Keep waiting_since so open! → AutoAssignment sees the customer still waiting.
      message = conversation.messages.build(
        account_id: conversation.account_id,
        inbox_id: conversation.inbox_id,
        message_type: :outgoing,
        private: false,
        sender: assistant,
        content: handoff_content(conversation, assistant)
      )
      message.preserve_waiting_since = true
      message.save!
    end

    conversation.bot_handoff!
    conversation.add_labels([LABEL]) unless conversation.label_list.map(&:downcase).include?(LABEL)
  ensure
    Current.reset
  end

  def handoff_content(conversation, assistant)
    if out_of_office_handoff_applicable?(conversation, assistant)
      return assistant.config['out_of_office_handoff_message'].presence
    end

    assistant.config['handoff_message'].presence || HANDOFF_CONTENT
  end

  # Keep parity with ResponseBuilderJob: when inbox working hours are off,
  # GamesSafari still treats human coverage as BRT 11h–22h.
  def out_of_office_handoff_applicable?(conversation, assistant)
    return false if conversation.campaign.present?
    return false if assistant.config['out_of_office_handoff_message'].blank?

    inbox = conversation.inbox
    return inbox.out_of_office? if inbox.working_hours_enabled?

    now_brt = Time.current.in_time_zone(inbox.timezone.presence || 'America/Sao_Paulo')
    now_brt.hour < 11 || now_brt.hour >= 22
  end

  def recent_handoff_message?(conversation, assistant)
    contents = [
      assistant.config['handoff_message'].presence || HANDOFF_CONTENT,
      assistant.config['out_of_office_handoff_message'].presence
    ].compact.uniq

    conversation.messages.outgoing.where(private: false, sender: assistant)
                .where('created_at > ?', 10.minutes.ago)
                .where(content: contents)
                .exists?
  end
end
