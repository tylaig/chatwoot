require 'rails_helper'

RSpec.describe Captain::SilenceHandoffJob, type: :job do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:assistant) do
    create(
      :captain_assistant,
      account: account,
      config: {
        'handoff_message' => described_class::HANDOFF_CONTENT,
        'out_of_office_handoff_message' => 'Fora do horário: seu atendimento ficou na fila até as 11h.'
      }
    )
  end
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:message_attrs) { { conversation: conversation, account: account, inbox: inbox } }

  before do
    create(:captain_inbox, captain_assistant: assistant, inbox: inbox)
  end

  it 'hands off when the latest public message is incoming, even if an older one is outgoing' do
    create(:message, **message_attrs, message_type: :outgoing, created_at: 10.minutes.ago)
    create(:message, **message_attrs, message_type: :incoming, created_at: 5.minutes.ago)
    conversation.update_columns(status: :pending, waiting_since: 5.minutes.ago)

    described_class.perform_now(account.id)

    expect(conversation.reload.status).to eq('open')
    expect(conversation.label_list).to include(described_class::LABEL)
  end

  it 'hands off when an activity message follows the customer incoming message' do
    create(:message, **message_attrs, message_type: :incoming, created_at: 5.minutes.ago)
    create(:message, **message_attrs, message_type: :activity, created_at: 3.minutes.ago)
    conversation.update_columns(status: :pending, waiting_since: 5.minutes.ago)

    described_class.perform_now(account.id)

    expect(conversation.reload.status).to eq('open')
    expect(conversation.label_list).to include(described_class::LABEL)
  end

  it 'does not hand off when the latest public message is outgoing, even if an older one is incoming' do
    create(:message, **message_attrs, message_type: :incoming, created_at: 10.minutes.ago)
    create(:message, **message_attrs, message_type: :outgoing, created_at: 5.minutes.ago)
    conversation.update_columns(status: :pending, waiting_since: 10.minutes.ago)

    described_class.perform_now(account.id)

    expect(conversation.reload.status).to eq('pending')
    expect(conversation.label_list).not_to include(described_class::LABEL)
  end

  context 'when outside business hours' do
    before do
      inbox.update!(
        working_hours_enabled: true,
        timezone: 'America/Sao_Paulo',
        out_of_office_message: 'Closed'
      )
      inbox.working_hours.find_by(day_of_week: Time.current.in_time_zone(inbox.timezone).wday).update!(
        closed_all_day: true
      )
      create(:message, **message_attrs, message_type: :incoming, created_at: 5.minutes.ago)
      conversation.update_columns(status: :pending, waiting_since: 5.minutes.ago)
    end

    it 'sends the out-of-office handoff message instead of the in-hours copy' do
      described_class.perform_now(account.id)

      expect(conversation.reload.status).to eq('open')
      expect(conversation.messages.outgoing.where(private: false, sender: assistant).last.content)
        .to eq('Fora do horário: seu atendimento ficou na fila até as 11h.')
    end
  end

  context 'when inbox working hours are disabled' do
    before do
      inbox.update!(working_hours_enabled: false, timezone: 'UTC')
      create(:message, **message_attrs, message_type: :incoming, created_at: 5.minutes.ago)
      conversation.update_columns(status: :pending, waiting_since: 5.minutes.ago)
    end

    it 'uses the BRT 11h–22h fallback for the out-of-office handoff copy' do
      travel_to Time.find_zone('America/Sao_Paulo').local(2026, 12, 7, 22, 30) do
        described_class.perform_now(account.id)
      end

      expect(conversation.reload.messages.outgoing.where(private: false, sender: assistant).last.content)
        .to eq('Fora do horário: seu atendimento ficou na fila até as 11h.')
    end
  end
end
