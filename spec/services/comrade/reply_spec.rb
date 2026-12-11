# The prefs injection is the voice contract's moving part: the base
# prompt is the constitution, prefs are the reader's stated lines on top
# of it, and the commune gets neither beyond the constitution. Mechanics
# specs — what reaches the wire, never what renders.
require 'rails_helper'

RSpec.describe Comrade::Reply do
  before { ENV['COMRADE_LLM_MODEL'] = 'test-model' }

  def system_messages(conversation)
    described_class.new(conversation: conversation, content: 'a question')
      .send(:payload)[:messages].select { |message| message[:role] == 'system' }
  end

  describe 'the prefs injection' do
    it 'layers the comrade\'s prefs as a second system message' do
      rsl = Comrade::Enlistee.create!(name: 'rsl', prefs: { 'jargon' => 'keep it simple — plain words, small pieces' })
      conversation = Conversation.create!(comrade: rsl)

      expect(system_messages(conversation).count).to eq(2)
      expect(system_messages(conversation).last[:content]).to include('keep it simple — plain words, small pieces')
    end

    it 'skips the injection when prefs are empty — factory voice' do
      rsl = Comrade::Enlistee.create!(name: 'rsl')
      conversation = Conversation.create!(comrade: rsl)

      expect(system_messages(conversation).count).to eq(1)
    end

    it 'skips the injection for the commune — no row, no prefs' do
      conversation = Conversation.create!

      expect(system_messages(conversation).count).to eq(1)
    end
  end

  describe 'the citations storage contract' do
    # The [n] markers' ground truth is the wire's own numbering, so the
    # citation list persists in wire order — duplicates included. The
    # render's positional fallback (SourcesHelper.resolution_map) is
    # exact only while this holds; a uniq here silently reintroduces the
    # footerless-answer bug of 2026-11-12 (a repeated url shifted every
    # later marker by one).

    # :reek:UtilityFunction — spec fixture, stateless by design.
    def search_frame(calls)
      tool_calls = calls.each_with_index.to_h do |(name, arguments), index|
        [index, { id: "call_#{ index }", name: name, arguments: JSON.generate(arguments) }]
      end
      { content: nil, tool_calls: tool_calls }
    end

    # :reek:TooManyStatements — one test setup; splitting the stubs from
    # the drive adds indirection to a fixture.
    def drive_reply(conversation, frames, search_results)
      reply = Comrade::Reply.new(conversation: conversation, content: 'a question')
      reply.append_message(role: 'user', content: 'a question')
      allow(Comrade::Reply::TurnLane).to receive(:build).and_return(
        instance_double(Comrade::Reply::TurnLane, kind: 'legacy', model: 'test-model', effort: nil)
      )
      allow(reply).to receive(:stream_pass).and_return(*frames)
      allow(Comrade::Tools::WebSearch).to receive(:call).and_return(*search_results)

      events = []
      reply.enumerator.each { |event| events << event }
      events
    end

    it 'persists citations in wire order, duplicates included' do
      conversation = Conversation.create!
      # Two parallel searches surface the same url once each — the wire
      # numbers it [2] and [3]; both entries must survive to the row.
      frames = [
        search_frame([
          ['web_search', { query: 'lanterns' }],
          ['web_search', { query: 'canceled' }],
        ]),
        { content: 'Answer text', tool_calls: {} },
      ]
      searches = [
        [{ 'title' => 'Forbes', 'url' => 'https://forbes.com/lanterns' },
         { 'title' => 'Complex', 'url' => 'https://complex.com/lanterns' }],
        [{ 'title' => 'Complex again', 'url' => 'https://complex.com/lanterns' },
         { 'title' => 'Polygon', 'url' => 'https://polygon.com/lanterns' }],
      ]

      events = drive_reply(conversation, frames, searches)
      row = conversation.messages.order(:id).last

      expect(row.citations.map { |citation| citation['url'] }).to eq(
        ['https://forbes.com/lanterns', 'https://complex.com/lanterns', 'https://complex.com/lanterns', 'https://polygon.com/lanterns']
      )
      event = events.detect { |e| e[:type] == 'citations' }
      expect(event[:citations].map { |citation| citation[:url] }).to eq(row.citations.map { |citation| citation['url'] })
    end
  end

  describe 'the tool rounds' do
    # Externals stubbed at the boundaries the loop owns: the wire frames
    # arrive via stream_pass, the tools answer via their service classes.
    # What's under test is the loop's own mechanics — what persists, what
    # numbers, what the cap pass carries.

    # :reek:UtilityFunction — spec fixture, stateless by design.
    def search_frame(calls)
      tool_calls = calls.each_with_index.to_h do |(name, arguments), index|
        [index, { id: "call_#{ index }", name: name, arguments: JSON.generate(arguments) }]
      end
      { content: nil, tool_calls: tool_calls }
    end

    def stub_lane
      allow(Comrade::Reply::TurnLane).to receive(:build).and_return(
        instance_double(Comrade::Reply::TurnLane, kind: 'legacy', model: 'test-model', effort: nil)
      )
    end

    it 'persists the round and keeps numbering continuous across rounds' do
      conversation = Conversation.create!
      frames = [
        search_frame([['web_search', { query: 'lanterns' }]]),
        search_frame([['web_search', { query: 'moths' }], ['fetch_page', { url: 'https://moths.dev/field' }]]),
        { content: 'Answer text', tool_calls: {} },
      ]
      reply = Comrade::Reply.new(conversation: conversation, content: 'a question')
      reply.append_message(role: 'user', content: 'a question')
      stub_lane
      allow(reply).to receive(:stream_pass).and_return(*frames)
      allow(Comrade::Tools::WebSearch).to receive(:call).and_return(
        [{ 'title' => 'Forbes', 'url' => 'https://forbes.com/lanterns', 'content' => 'glow' }],
        [{ 'title' => 'Polygon', 'url' => 'https://polygon.com/moths', 'content' => 'dust' }],
      )
      allow(Comrade::Tools::FetchPage).to receive(:call).and_return('the page text')

      reply.enumerator.each { |event| event }

      roles = conversation.messages.order(:id).pluck(:role)
      expect(roles).to eq(%w[user assistant tool assistant tool tool assistant])
      tool_rows = conversation.messages.where(role: 'tool').order(:id)
      expect(tool_rows.pluck(:tool_name)).to eq(%w[web_search web_search fetch_page])
      expect(tool_rows.first.tool_payload['tool_call_id']).to eq('call_0')
      # Round one's single result is [1]; round two numbers on from it —
      # the fetch lands at [3], not a per-round restart.
      expect(tool_rows.third.content).to include('[3] https://moths.dev/field')
      answer = conversation.messages.order(:id).last
      expect(answer.citations.map { |citation| citation['url'] }).to eq(
        ['https://forbes.com/lanterns', 'https://polygon.com/moths', 'https://moths.dev/field']
      )
    end

    it 'answers from the cap pass when every round wants more tools' do
      conversation = Conversation.create!
      tool_frame = search_frame([['web_search', { query: 'lanterns' }]])
      frames = [tool_frame, tool_frame, tool_frame, { content: 'Final answer', tool_calls: {} }]
      reply = Comrade::Reply.new(conversation: conversation, content: 'a question')
      reply.append_message(role: 'user', content: 'a question')
      stub_lane
      passes = []
      allow(reply).to receive(:stream_pass) do |**arguments|
        passes << arguments
        frames.shift
      end
      allow(Comrade::Tools::WebSearch).to receive(:call).and_return([])

      reply.enumerator.each { |event| event }

      expect(passes.length).to eq(4)
      expect(passes.last[:tool_definitions]).to eq([])
      expect(passes.last[:final_instruction]).to eq(Comrade::Reply::FINAL_ANSWER_DIRECTIVE)
      expect(conversation.messages.order(:id).last.content).to eq('Final answer')
    end

    it 'rides image mode with web_search off the table' do
      rsl = Comrade::Enlistee.create!(name: 'image-rider')
      conversation = Conversation.create!(comrade: rsl)
      reply = Comrade::Reply.new(conversation: conversation, content: 'pictures', mode: 'images')
      stub_lane

      payload = reply.send(:payload)

      names = payload[:tools].map { |definition| definition.dig(:function, :name) }
      expect(names).to eq(%w[image_search fetch_page])
      directives = payload[:messages].select { |message| message[:role] == 'system' }.last[:content]
      expect(directives).to include(Comrade::Reply::IMAGE_MODE_DIRECTIVE.strip)
    end

    it 'offers the read_image escape hatch only when the turn carries attachments' do
      conversation = Conversation.create!
      bare = Comrade::Reply.new(conversation: conversation, content: 'a question')
      stub_lane
      expect(bare.send(:turn_tools).map { |d| d.dig(:function, :name) }).not_to include('read_image')

      bare.append_message(role: 'user', content: 'a question', images: [
        { 'key' => 'abc123', 'width' => 800, 'height' => 600, 'content_type' => 'image/png' },
      ])
      expect(bare.send(:turn_tools).map { |d| d.dig(:function, :name) }).to include('read_image')
    end

    it 'answers a read_image miss from the transcript, not the disk' do
      conversation = Conversation.create!
      reply = Comrade::Reply.new(conversation: conversation, content: 'a question')
      reply.append_message(role: 'user', content: 'a question', images: [
        { 'key' => 'abc123', 'width' => 800, 'height' => 600, 'content_type' => 'image/png' },
      ])
      stub_lane
      frames = [
        search_frame([['read_image', { key: 'nosuchkey' }]]),
        { content: 'Answer', tool_calls: {} },
      ]
      allow(reply).to receive(:stream_pass).and_return(*frames)

      reply.enumerator.each { |event| event }

      row = conversation.messages.where(role: 'tool').last
      expect(row.content).to include('No attached image has key nosuchkey')
    end

    it 'answers a read_image hit with the full-resolution copy' do
      conversation = Conversation.create!
      reply = Comrade::Reply.new(conversation: conversation, content: 'a question')
      reply.append_message(role: 'user', content: 'a question', images: [{
        'key' => 'abc123', 'width' => 800, 'height' => 600, 'content_type' => 'image/png',
        'full' => { 'key' => 'full999', 'width' => 4000, 'height' => 3000, 'content_type' => 'image/png' },
      }])
      stub_lane
      frames = [
        search_frame([['read_image', { key: 'full999' }]]),
        { content: 'Answer', tool_calls: {} },
      ]
      allow(reply).to receive(:stream_pass).and_return(*frames)

      reply.enumerator.each { |event| event }

      row = conversation.messages.where(role: 'tool').last
      expect(row.content).to include('Full-resolution copy of attachment full999')
      expect(row.tool_payload['image']['key']).to eq('full999')
    end

    it 'answers an unknown tool without dying' do
      conversation = Conversation.create!
      reply = Comrade::Reply.new(conversation: conversation, content: 'a question')
      reply.append_message(role: 'user', content: 'a question')
      stub_lane
      frames = [
        search_frame([['spreadsheet', { cells: 'A1' }]]),
        { content: 'Answer', tool_calls: {} },
      ]
      allow(reply).to receive(:stream_pass).and_return(*frames)

      reply.enumerator.each { |event| event }

      row = conversation.messages.where(role: 'tool').last
      expect(row.content).to eq('Unknown tool: spreadsheet')
    end

    it 'answers unparseable tool arguments without dying' do
      # The parse happens in run_tool_call, whose JSON::ParserError
      # rescue answers the miss as a tool result — the model corrects
      # course instead of the stream dying.
      conversation = Conversation.create!
      reply = Comrade::Reply.new(conversation: conversation, content: 'a question')
      reply.append_message(role: 'user', content: 'a question')
      stub_lane
      frames = [
        { content: nil, tool_calls: { 0 => { id: 'call_0', name: 'web_search', arguments: '{not json' } } },
        { content: 'Answer', tool_calls: {} },
      ]
      allow(reply).to receive(:stream_pass).and_return(*frames)

      reply.enumerator.each { |event| event }

      row = conversation.messages.where(role: 'tool').last
      expect(row.content).to eq('Invalid tool arguments')
      expect(row.tool_payload['tool_call_id']).to eq('call_0')
    end
  end
end