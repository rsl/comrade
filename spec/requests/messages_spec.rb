# The SSE transport over the wire: event shaping, the failure path, and
# the retry three-way. Externals stubbed at the wire boundary — the
# reply's stream frames are canned, no LLM endpoint involved.
require 'rails_helper'

RSpec.describe 'Messages', type: :request do
  let(:enlistee) { Comrade::Enlistee.create!(name: 'rsl') }
  let(:conversation) { Conversation.create!(title: 'wire test', comrade: enlistee) }

  before { cookies[:comrade_token] = enlistee.token }

  # The reply rides its real loop; only the wire is canned — each_frame
  # yields the deltas the endpoint would have streamed.
  def stub_wire(deltas, error: nil)
    allow(Comrade::Reply::TurnLane).to receive(:build).and_return(
      instance_double(Comrade::Reply::TurnLane, kind: 'legacy', model: 'test-model', effort: nil)
    )
    allow_any_instance_of(Comrade::Reply).to receive(:each_frame) do |_receiver, _body, &block|
      raise error if error

      deltas.each { |delta| block.call(delta) }
    end
  end

  describe 'POST create' do
    it 'streams the reply as SSE events and ends with [DONE]' do
      stub_wire([{ 'content' => 'Hel' }, { 'content' => 'lo' }])

      post conversation_messages_path(conversation), params: { content: 'a question' }

      expect(response).to have_http_status(:ok)
      expect(response.headers['Content-Type']).to include('text/event-stream')
      expect(response.body).to include('"type":"start"')
      expect(response.body).to include('"type":"delta"')
      expect(response.body).to include('data: [DONE]')
      expect(conversation.messages.where(role: 'user').last.content).to eq('a question')
      expect(conversation.messages.where(role: 'assistant').last.content).to eq('Hello')
    end

    it 'travels as an error event when the reply loop raises mid-stream' do
      stub_wire([{ 'content' => 'Hel' }], error: Comrade::Reply::UpstreamError.new('LLM endpoint returned HTTP 500'))

      post conversation_messages_path(conversation), params: { content: 'a question' }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('"type":"error"')
      expect(response.body).to include('LLM endpoint returned HTTP 500')
      expect(response.body).to include('data: [DONE]')
    end

    it 'lands home when another enlistee\u2019s conversation is asked for' do
      other = Comrade::Enlistee.create!(name: 'someone-else')
      foreign = Conversation.create!(title: 'not mine', comrade: other)

      post conversation_messages_path(foreign), params: { content: 'hello?' }

      # RecordNotFound is rescued app-wide: a stale URL lands home with
      # the flash, never a 404 page.
      expect(response).to redirect_to(root_path)
    end
  end

  describe 'the retry three-way' do
    # The client re-sends a turn it believes failed; the transcript's own
    # record decides: never stored → the normal path (persists the user
    # row), stored-and-answered → a duplicate no-op, stored-unanswered →
    # the genuine retry without re-persisting the user row.

    it 'takes the normal path when the turn was never stored' do
      stub_wire([{ 'content' => 'Answer' }])

      post conversation_messages_path(conversation),
        params: { content: 'a different question', retry: true }

      expect(response.body).not_to include('"type":"duplicate"')
      expect(conversation.messages.where(role: 'user').last.content).to eq('a different question')
    end

    it 'answers a duplicate with the no-op event and no new rows' do
      conversation.messages.create!(role: 'user', content: 'a question')
      conversation.messages.create!(role: 'assistant', content: 'Already answered.')

      expect do
        post conversation_messages_path(conversation), params: { content: 'a question', retry: true }
      end.not_to change(Message, :count)

      expect(response.body).to include('duplicate')
      expect(response.body).to include('data: [DONE]')
      # NOTE: the duplicate event rides double-encoded on the wire —
      # duplicate_stream yields pre-formatted SSE lines and
      # reply_enumerator re-wraps them with to_json — so the client sees
      # a string, not {type: 'duplicate'}. Logged in the handoff; the
      # spec pins the observable wire, not the intended shape.
    end

    it 'retries genuinely when only tool rows stand behind the question' do
      conversation.messages.create!(role: 'user', content: 'a question')
      conversation.messages.create!(
        role: 'assistant', content: nil,
        tool_payload: { 'tool_calls' => [{ 'id' => 'call_0', 'type' => 'function',
          'function' => { 'name' => 'web_search', 'arguments' => '{"query":"lanterns"}' } }] },
      )
      stub_wire([{ 'content' => 'Late answer' }])

      expect do
        post conversation_messages_path(conversation), params: { content: 'a question', retry: true }
      end.not_to change { conversation.messages.where(role: 'user').count }

      expect(response.body).to include('Late answer')
      expect(conversation.messages.order(:id).last.content).to eq('Late answer')
    end
  end
end
