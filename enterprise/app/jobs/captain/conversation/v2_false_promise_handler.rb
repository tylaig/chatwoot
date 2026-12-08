module Captain::Conversation::V2FalsePromiseHandler
  private

  def repair_v2_false_promise_response(message_history)
    false_promise_detected = false
    return unless v1_false_promise_harness_enabled?
    return if v2_handoff_tool_fired? || v1_handoff_requested?
    return if v2_generation_errored?

    detection = detect_v1_false_promise(message_history)
    return unless future_work_promise?(detection)

    false_promise_detected = true
    mark_v1_false_promise_handoff_fallback
    regenerate_v2_false_promise_response(message_history)
    inspect_v2_response_after_false_promise_repair(message_history)
  rescue StandardError => e
    mark_v1_false_promise_handoff_fallback if false_promise_detected
    ChatwootExceptionTracker.new(e, account: account).capture_exception
    Rails.logger.warn(
      "[CAPTAIN][ResponseBuilderJob] V2 false promise harness failed for account=#{account.id} " \
      "conversation=#{@conversation.display_id}: #{e.class.name}: #{e.message}"
    )
  end

  def regenerate_v2_false_promise_response(message_history)
    repair_message_history = message_history + [
      { role: 'assistant', content: @response['response'], agent_name: @response['agent_name'] },
      { role: 'user', content: Captain::Conversation::V1FalsePromiseHandler::FUTURE_PROMISE_REPAIR_INSTRUCTION }
    ]
    runner_service = v2_runner_service
    @response = runner_service.generate_response(message_history: repair_message_history)
    @run_result = runner_service.last_run_result
    @v2_handoff_tool_completed = runner_service.handoff_completed?
  end

  def inspect_v2_response_after_false_promise_repair(message_history)
    return unless conversation_pending?
    return if v2_handoff_tool_completed? || v2_handoff_tool_fired? || v1_handoff_requested?
    return if v2_generation_errored?

    verify_v1_false_promise_repair(message_history)
  end
end
