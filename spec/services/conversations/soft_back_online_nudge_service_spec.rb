require 'rails_helper'

RSpec.describe Conversations::SoftBackOnlineNudgeService do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox) }
  let(:shift_open) do
    ActiveSupport::TimeZone['America/Sao_Paulo'].now.beginning_of_day + 11.hours
  end

  around do |example|
    with_modified_env(
      'SOFT_BACK_ONLINE_NUDGE_ACCOUNT_ID' => account.id.to_s,
      'SOFT_BACK_ONLINE_NUDGE_INBOX_IDS' => inbox.id.to_s
    ) { example.run }
  end

  def build_waiting_conversation(status: :open, waiting_since: shift_open - 2.hours, last_activity_at: 1.hour.ago)
    create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      status: status,
      waiting_since: waiting_since,
      last_activity_at: last_activity_at
    )
  end

  describe '#perform' do
it 'returns account_id_missing when account id is blank' do
      result = described_class.new(account_id: '', inbox_ids: [inbox.id]).perform
      expect(result[:reason]).to eq('account_id_missing')
      expect(result[:sent]).to eq(0)
    end

    it 'dry-runs eligible open/snoozed conversations waiting since before shift open' do
      eligible_open = build_waiting_conversation(status: :open)
      eligible_snoozed = build_waiting_conversation(status: :snoozed)
      # resolved / pending / waiting after open / stale activity excluded
      create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                            status: :resolved, waiting_since: shift_open - 1.hour)
      create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                            status: :pending, waiting_since: shift_open - 1.hour, last_activity_at: 1.hour.ago)
      build_waiting_conversation(waiting_since: shift_open + 30.minutes)
      build_waiting_conversation(last_activity_at: 30.days.ago)

      result = described_class.new(dry_run: true).perform

      expect(result[:dry_run]).to be(true)
      expect(result[:eligible]).to eq(2)
      expect(result[:conversation_ids]).to contain_exactly(eligible_open.id, eligible_snoozed.id)
      expect(result[:sent]).to eq(0)
      expect(Message.where("additional_attributes->>'campaign_id' = ?", 'gs_soft_back_online')).to be_empty
    end

    it 'sends the soft message without snoozing, assigning, or clearing waiting_since' do
      conversation = build_waiting_conversation(status: :snoozed)
      waiting = conversation.waiting_since

      result = described_class.new(dry_run: false).perform

      conversation.reload
      message = conversation.messages.outgoing.last

      expect(result[:sent]).to eq(1)
      expect(message.content).to include('Estamos de volta ao nosso horário de atendimento')
      expect(message.content).not_to match(/reenvie|informe novamente|descreva/i)
      expect(message.additional_attributes['campaign_id']).to eq('gs_soft_back_online')
      expect(message.additional_attributes['soft_back_online_nudge']).to be(true)
      expect(conversation.status).to eq('snoozed')
      expect(conversation.assignee_id).to be_nil
      expect(conversation.waiting_since).to be_within(1.second).of(waiting)
    end

    it 'skips conversations already nudged in the dedupe window' do
      conversation = build_waiting_conversation
      conversation.messages.create!(
        account: account,
        inbox: inbox,
        message_type: :outgoing,
        private: false,
        content: Conversations::SoftBackOnlineNudgeService::DEFAULT_MESSAGE,
        additional_attributes: { 'campaign_id' => 'gs_soft_back_online', 'soft_back_online_nudge' => true }
      )

      result = described_class.new(dry_run: false).perform

      expect(result[:eligible]).to eq(0)
      expect(result[:sent]).to eq(0)
      expect(conversation.messages.outgoing.count).to eq(1)
    end

    it 'skips channels outside the messaging window' do
      conversation = build_waiting_conversation
      allow_any_instance_of(Conversation).to receive(:can_reply?).and_return(false)

      result = described_class.new(dry_run: false).perform

      expect(result[:sent]).to eq(0)
      expect(result[:skipped_cannot_reply]).to eq(1)
      expect(conversation.messages.outgoing.count).to eq(0)
    end
  end
end
