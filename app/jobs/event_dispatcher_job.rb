class EventDispatcherJob < ApplicationJob
  # Stay on `high` (not `critical`): ActionCableBroadcastJob and SendReplyJob own
  # `critical` so websockets and outbound delivery are not starved by this fan-out.
  # Noisy events are routed off `high` in AsyncDispatcher.
  queue_as :high

  def perform(event_name, timestamp, data)
    Rails.configuration.dispatcher.async_dispatcher.publish_event(event_name, timestamp, data)
  end
end
