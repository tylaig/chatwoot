require 'rails_helper'
describe AsyncDispatcher do
  subject(:dispatcher) { described_class.new }

  let!(:conversation) { create(:conversation) }
  let(:timestamp) { Time.zone.now }
  let(:event_data) { { conversation: conversation } }

  describe '#dispatch' do
    it 'enqueues regular events on the job default queue routing' do
      expect(EventDispatcherJob).to receive(:perform_later).with('conversation.created', timestamp, event_data).once
      dispatcher.dispatch('conversation.created', timestamp, event_data)
    end

    it 'routes presence events to the low queue' do
      job = class_double(EventDispatcherJob)
      expect(EventDispatcherJob).to receive(:set).with(queue: :low).and_return(job)
      expect(job).to receive(:perform_later).with(Events::Types::CONVERSATION_TYPING_ON, timestamp, event_data).once

      dispatcher.dispatch(Events::Types::CONVERSATION_TYPING_ON, timestamp, event_data)
    end

    it 'routes noisy read/update events to the default queue' do
      job = class_double(EventDispatcherJob)
      expect(EventDispatcherJob).to receive(:set).with(queue: :default).and_return(job)
      expect(job).to receive(:perform_later).with(Events::Types::MESSAGE_UPDATED, timestamp, event_data).once

      dispatcher.dispatch(Events::Types::MESSAGE_UPDATED, timestamp, event_data)
    end
  end
end
