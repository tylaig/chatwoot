require 'rails_helper'

RSpec.describe Conversations::SoftBackOnlineNudgeJob, type: :job do
  it 'delegates to SoftBackOnlineNudgeService' do
    service = instance_double(Conversations::SoftBackOnlineNudgeService, perform: { sent: 0 })
    expect(Conversations::SoftBackOnlineNudgeService).to receive(:new).with(dry_run: false).and_return(service)
    expect(service).to receive(:perform)

    described_class.new.perform
  end

  it 'passes dry_run through' do
    service = instance_double(Conversations::SoftBackOnlineNudgeService, perform: { dry_run: true })
    expect(Conversations::SoftBackOnlineNudgeService).to receive(:new).with(dry_run: true).and_return(service)
    expect(service).to receive(:perform)

    described_class.new.perform(dry_run: true)
  end
end
