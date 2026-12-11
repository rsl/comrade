# The frame navigation contract and the archive paths, over the wire.
# Externals stubbed at the service boundary: no LLM, no SearXNG, no
# Tavily anywhere in a request spec.
require 'rails_helper'

RSpec.describe 'Conversations', type: :request do
  let(:enlistee) { Comrade::Enlistee.create!(name: 'rsl') }

  before { cookies[:comrade_token] = enlistee.token }

  describe 'the frame navigation contract' do
    # The whole transcript column is one Turbo frame (#main); the rail's
    # rows live in a second srcless frame (#rail-recents) refetched after
    # each main navigation. The full page carries both; a frame request
    # carries only its own frame, re-wrapped by the frame layout.

    let(:conversation) { Conversation.create!(title: 'lanterns', comrade: enlistee) }

    it 'renders the full page with both frames on a plain visit' do
      get conversation_path(conversation)

      expect(response.body).to include('turbo-frame id="main"')
      expect(response.body).to include('turbo-frame id="rail-recents"')
      expect(response.body).to include('c-mast-band')
    end

    it 'answers a main-frame request with the frame-wrapped column alone' do
      get conversation_path(conversation), headers: { 'Turbo-Frame' => 'main' }

      expect(response.body).to include('turbo-frame id="main"')
      expect(response.body).not_to include('c-mast-band')
    end

    it 'answers a rail-recents request with the frame-wrapped rows alone' do
      conversation
      get root_path, headers: { 'Turbo-Frame' => 'rail-recents' }

      expect(response.body).to include('turbo-frame id="rail-recents"')
      expect(response.body).to include('lanterns')
      expect(response.body).not_to include('c-mast-band')
    end
  end

  describe 'the archive paths' do
    let!(:conversation) { Conversation.create!(title: 'archival', comrade: enlistee) }

    it 'removes both row targets in place for a Turbo Stream client' do
      patch archive_conversation_path(conversation), as: :turbo_stream

      expect(response).to have_http_status(:ok)
      expect(response.body.scan('turbo-stream action="remove"').count).to eq(2)
      expect(response.body).to include('target="conversation_%d"' % conversation.id)
      expect(response.body).to include('target="listing_conversation_%d"' % conversation.id)
      expect(conversation.reload.archived?).to be(true)
    end

    it 'falls back to a redirect when the client cannot swap the row' do
      patch archive_conversation_path(conversation)

      expect(response).to redirect_to(root_path)
      expect(conversation.reload.archived?).to be(true)
    end

    it 'redirects back when archiving the page under the reader' do
      patch archive_conversation_path(conversation),
        headers: { 'Accept' => 'text/vnd.turbo-stream.html, text/html, */*', 'Referer' => conversation_url(conversation) }

      # redirect_back_or_to prefers the referer — the page under the
      # reader is where it lands.
      expect(response).to redirect_to(conversation_path(conversation))
      expect(conversation.reload.archived?).to be(true)
    end

    it 'resurrects on unarchive and redirects' do
      conversation.archive

      patch unarchive_conversation_path(conversation)

      expect(response).to redirect_to(root_path)
      expect(conversation.reload.archived?).to be(false)
    end
  end

  describe 'the first exchange' do
    let(:stream) do
      Enumerator.new do |yielder|
        yielder << { type: 'start', model: 'test-model' }
        yielder << { type: 'delta', text: 'Hello' }
      end
    end

    it 'answers a blank turn with the validation shape' do
      post conversations_path, params: { content: '   ' }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Content can't be blank")
      expect(Conversation.count).to eq(0)
    end

    it 'creates the conversation and streams the reply in one roundtrip' do
      allow(Comrade::Reply).to receive(:call).and_return(stream)

      post conversations_path, params: { content: 'what keeps the lantern lit?' }

      expect(response).to have_http_status(:created)
      conversation = Conversation.last
      expect(response.headers['Location']).to eq(conversation_url(conversation))
      expect(response.headers['X-Conversation-Id']).to eq(conversation.id.to_s)
      expect(response.body).to include('"type":"delta"')
      expect(response.body).to include('data: [DONE]')
      expect(conversation.title).to eq('what keeps the lantern lit?')
      expect(conversation.comrade).to eq(enlistee)
    end
  end

  describe 'the server twin of a tool round' do
    # The reload render of a stored round: the tool_calls frame with null
    # content renders nothing itself, its chips group under the answer,
    # and the note card rides inside the answer article — the shape the
    # stream reader's client twin must match.

    let(:conversation) { Conversation.create!(title: 'round trip', comrade: enlistee) }

    before do
      conversation.messages.create!(role: 'user', content: 'a question')
      conversation.messages.create!(
        role: 'assistant', content: nil,
        tool_payload: { 'tool_calls' => [{ 'id' => 'call_0', 'type' => 'function',
          'function' => { 'name' => 'web_search', 'arguments' => '{"query":"lanterns"}' } }] },
      )
      conversation.messages.create!(
        role: 'tool', content: '[1] Forbes — https://forbes.com/lanterns',
        tool_name: 'web_search',
        tool_payload: { 'arguments' => { 'query' => 'lanterns' }, 'tool_call_id' => 'call_0' },
      )
      conversation.messages.create!(
        role: 'assistant', content: 'Kerosene [1], mostly.',
        citations: [{ 'title' => 'Forbes', 'url' => 'https://forbes.com/lanterns' }],
        stats: { 'model' => 'test-model', 'total_ms' => 1234 },
      )
    end

    it 'renders the round as chips, one answer, and the note card' do
      get conversation_path(conversation)

      expect(response.body.scan('c-tool-chip').count).to eq(1)
      expect(response.body).to include('searched for:')
      expect(response.body.scan('class="c-answer"').count).to eq(1)
      # The resolved [1] renders as the citation superscript — the
      # sentinel pair survives the markdown render, the sup markup is
      # byte-identical with the stream reader's citeSupHtml.
      expect(response.body).to include(
        '<sup class="c-cite" data-action="click->stream-reader#flashCite" data-cite-n="1">1</sup>'
      )
      expect(response.body).not_to include('[1]')
      # The null-content tool_calls frame must not become a second answer
      # article — the chips stay pending for the answering turn.
      expect(response.body).to include('c-note')
      expect(response.body).to include('total 1.2s')
    end
  end
end
