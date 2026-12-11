module ConversationsHelper
  # The chat surface: transcript plus query form under one Stimulus root,
  # so the stream-reader controller can reach both. `fresh` marks the
  # index form — its first exchange streams in place, then Turbo visits
  # the conversation's permanent address.
  def chat_surface(endpoint:, fresh:, conversation: nil, messages: [])
    render 'chat', endpoint:, fresh:, conversation:, messages:
  end

  # The provenance segment of the answer's footer line: the turn's total
  # time — from the row's stats jsonb. On the latest stats answer it is
  # the click target that toggles the foreman's log; on older answers
  # plain text. Empty when the row carries no stats (steered partials,
  # older answers without). Byte-identical with the stream reader's
  # statsSegment; the post-first-reply Turbo.visit swaps one for the other.
  # :reek:BooleanParameter — the partial owns the latest-stats decision
  # and hands it down as the flag.
  # :reek:ControlParameter — the flag picks the toggle target versus
  # plain text; the branch lives here so the twin's markup contract
  # stays in one method.
  def stats_segment(message, clickable: false)
    stats = message.stats
    return '' if stats.blank? || stats['total_ms'].blank?

    total = "total #{ stat_seconds(stats['total_ms']) }"
    inner =
      if clickable
        tag.span(
          total,
          class: 'cursor-pointer hover:text-newsprint',
          data: { action: 'click->stream-reader#toggleTurnLog' },
        )
      else
        total
      end
    safe_join([' · ', inner])
  end

  def stat_seconds(milliseconds)
    "#{ (milliseconds.to_f / 1000).round(1) }s"
  end

  # The id of the conversation's most recent answer carrying stats — the
  # only turn whose foreman's log rides the action line. Steered partials
  # persist stats-less, so it lands on the last completed answer.
  def turn_status_id(messages)
    messages.reverse.detect { |turn| turn.role == 'assistant' && turn.stats.present? }&.id
  end

  # The action line's dot: gold marks a completed turn, and every
  # completed turn's line carries one — red pulsing stays the working
  # mark (streaming only). Byte-twin of the stream reader's completion
  # markup.
  def standing_dot
    tag.span(class: 'live-dot mr-2 inline-block h-1.5 w-1.5 rounded-full bg-gold')
  end

  # The foreman's timestamped log, collapsed under the merged action line
  # and opened from the total time. Empty when the turn kept no log.
  # Byte-twin of the stream reader's appendTurnLogPre.
  def turn_log_pre(message)
    return '' if message.stats['log'].blank?

    # Styling is the c-turn-log component class (application.css); `hidden`
    # is the collapsed state. Byte-twin of the stream reader's
    # appendTurnLogPre — same element, same classes, both renders.
    tag.pre(message.stats['log'].join("\n"), class: 'c-turn-log hidden')
  end

  # The pending turn: the transcript's last user row with no assistant
  # answer after it — a stream that died mid-answer, or a search-handoff
  # GET that booted the turn and left the answer to the reader's arrival.
  # Ruby twin of the reply retry's three-way case: the marker the stream
  # reader acts on must agree with what the server will decide on resume,
  # or the auto-resumed turn would double-persist the answer. Nil when
  # nothing is pending.
  def pending_user_row(messages)
    last_user = messages.reverse.detect { |message| message.role == 'user' }
    return unless last_user
    return if answered?(messages, last_user)

    last_user
  end

  # The answer test is the retry machinery's own: an assistant row after
  # the question, its content present — nil (a tool_calls frame) doesn't
  # answer anything.
  def answered?(messages, last_user)
    messages.any? do |message|
      message.role == 'assistant' &&
        message.id > last_user.id &&
        message.content
    end
  end

  # The archive row's label: the conversation's whole first line — the
  # prompt as asked, not the 50-char title. First non-blank line of the
  # first user turn; the title stands in when the row has none.
  def archive_line(conversation)
    content = conversation.messages.where(role: 'user').order(:id).pick(:content)
    line = content.to_s.lines.map(&:strip).detect(&:present?)
    line.presence || conversation.title.presence || '(Untitled)'
  end

  # rubocop:disable Metrics/ParameterLists — the signature mirrors the
  # partial's locals one-to-one; bundling them would hide the contract
  # this delegator exists to expose.
  # :reek:LongParameterList — same reason: the signature mirrors the
  # partial's locals one-to-one.
  # :reek:BooleanParameter — turn_log rides as the partial's own flag.
  def message_turn(message, tool_notes:, double_check:, break_down:, turn_log: false, note: nil)
    render 'message', message:, tool_notes:, double_check:, break_down:, turn_log:, note:
  end
  # rubocop:enable Metrics/ParameterLists

  # The id of the conversation's most recent answer with content — the
  # only turn whose "break it down" link has a target ("break that down"
  # is conversation-wide; two links would be two guesses). Rides search
  # answers too: density isn't a memory-answer disease.
  def break_down_id(messages)
    messages.reverse.detect { |turn| turn.role == 'assistant' && turn.content.present? }&.id
  end

  # The conversation listings' buckets, in encounter order over the
  # created_at-desc list: Today, Yesterday, then Monday-anchored weeks
  # ("Week of Oct 26" — the current week included; only Today and
  # Yesterday get named). When the reader asked is the grouping the page
  # shows.
  def time_groups(conversations)
    groups = {}
    conversations.each do |conversation|
      label = time_bucket(conversation.created_at.to_date)
      (groups[label] ||= []) << conversation
    end
    groups
  end

  def time_bucket(date)
    today = Date.current
    return 'Today' if date == today
    return 'Yesterday' if date == today - 1

    "Week of #{ date.beginning_of_week.strftime('%b %-d') }"
  end

  # One exchange of the ledger transcript: a user turn, the tool rows
  # that answer into it, and the assistant answer (nil while pending).
  # `note` carries the exchange's margin-note number (nil when the
  # exchange renders no note). Consecutive tool rows group into the
  # following non-tool message; a tool_calls frame with no spoken content
  # renders nothing and must not flush the chips pending for the
  # answering turn. Tools trailing with no answer become their own bare
  # exchange (the stray branch renders them).
  # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity — one coherent scan; splitting it would hide the grouping shape behind indirection.
  # :reek:TooManyStatements — the grouping walk is one coherent scan.
  def grouped_exchanges(messages)
    exchanges = []
    pending = []
    open = nil
    noted = 0
    messages.each do |message|
      if message.role == 'tool'
        pending << message
      elsif message.role == 'assistant' && message.tool_payload.present? && message.content.blank?
        # Nothing spoken: render nothing, keep chips pending.
      elsif message.role == 'user'
        open = { user: message, answer: nil, tools: pending, note: nil }
        pending = []
        exchanges << open
      elsif open && !open[:answer]
        open[:answer] = message
        open[:tools] += pending
        pending = []
        noted += 1
        open[:note] = noted
      else
        open = { user: nil, answer: message, tools: pending, note: nil }
        pending = []
        noted += 1
        open[:note] = noted
        exchanges << open
      end
    end
    pending.each { |tool| exchanges << { user: nil, answer: nil, tools: [tool], note: nil } }
    exchanges
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity
end
