class AsyncDispatcher < BaseDispatcher
  # Typing/recording stay on `low`. Broader chatter that was measured starving
  # SendReplyJob for ~10h on Games Safari (2026-12-08) goes to `default` —
  # web_sidekiq weights `default` far above `low`, and Channel/Webhook listeners still run.
  PRESENCE_EVENTS = [
    Events::Types::CONVERSATION_TYPING_ON,
    Events::Types::CONVERSATION_TYPING_OFF,
    Events::Types::CONVERSATION_RECORDING
  ].freeze

  DEFAULT_PRIORITY_EVENTS = [
    Events::Types::CONVERSATION_UNREAD_COUNT_CHANGED,
    Events::Types::CONVERSATION_READ,
    Events::Types::MESSAGES_READ,
    Events::Types::CONTACT_UPDATED,
    Events::Types::MESSAGE_UPDATED
  ].freeze

  def dispatch(event_name, timestamp, data)
    if PRESENCE_EVENTS.include?(event_name)
      EventDispatcherJob.set(queue: :low).perform_later(event_name, timestamp, data)
    elsif DEFAULT_PRIORITY_EVENTS.include?(event_name)
      EventDispatcherJob.set(queue: :default).perform_later(event_name, timestamp, data)
    else
      EventDispatcherJob.perform_later(event_name, timestamp, data)
    end
  end

  def publish_event(event_name, timestamp, data)
    event_object = Events::Base.new(event_name, timestamp, data)
    publish(event_object.method_name, event_object)
  end

  def listeners
    [
      AutomationRuleListener.instance,
      CampaignListener.instance,
      CsatSurveyListener.instance,
      HookListener.instance,
      InstallationWebhookListener.instance,
      InternalChatListener.instance,
      NotificationListener.instance,
      ParticipationListener.instance,
      Conversations::UnreadCounts::Listener.instance,
      ReportingEventListener.instance,
      WebhookListener.instance,
      WorkflowListener.instance,
      ChannelListener.instance
    ]
  end
end

AsyncDispatcher.prepend_mod_with('AsyncDispatcher')
