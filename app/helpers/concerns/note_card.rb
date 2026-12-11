# The margin-note card: the exchange's numbered card and its source
# lines. A number appears on a line only when that number exists in the
# answer text (an inline marker, now a superscript); footer-fallback
# sources render numberless, and numbered lines close the card so
# nothing reads as nested under a number. Included by SourcesHelper;
# the stream reader's fillNote is the byte twin.
module NoteCard
  extend ActiveSupport::Concern

  # The turn's sources for its margin note card: the union of the
  # paragraphs' marker resolutions in first-appearance order, deduped by
  # url, each carrying the marker number that first cited it. Deep-lane
  # drift (a declared footer with no inline markers) falls back to the
  # footer's own declared list, resolved and deduped exactly like the
  # inline markers — the trailing-chip fallback's heir. Byte-shape twin
  # of the noteSources walk in the stream reader's renderCitations.
  # rubocop:disable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity — one coherent scan over the paragraphs' markers; the forks are the footer/positional map and the drift fallback.
  # :reek:TooManyStatements — the source walk is one coherent scan.
  def turn_sources(message)
    citations = message.citations || []
    body, footer_urls = footer_map(message.content)
    marker_urls, = resolution_map(footer_urls, citations)
    sources = []
    remember = ->(number, cited, numbered=true) {
      source = source_for(cited, citations)
      next if sources.any? { |known| known['url'] == source['url'] }

      # jsonb row data — string keys are the storage contract.
      # rubocop:disable-next Style/StringHashKeys
      sources << { 'n' => (numbered ? number : nil), 'url' => source['url'], 'title' => source['title'] }
    }
    body.split(/\n\n+/).each do |paragraph|
      paragraph.scan(/\[(\d+)\]/).map(&:first).map(&:to_i).each do |number|
        cited = marker_urls[number]
        remember.call(number, cited) if cited
      end
    end
    if sources.empty? && footer_urls.present?
      # Footer-fallback sources have no inline marker in the answer text,
      # so they carry no number — a number in col 2 must match a number
      # (a superscript) in col 1, or it dangles. They render numberless
      # and sort ahead of numbered lines so nothing follows a number.
      footer_urls.sort.each { |number, cited| remember.call(number, cited, false) }
    end
    sources
  end
  # rubocop:enable Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/MethodLength, Metrics/PerceivedComplexity

  # jsonb row data — string keys are the storage contract.
  def source_for(cited, citations)
    known = citations.detect { |citation| citation['url'] == cited['url'] }
    return known if known

    # rubocop:disable-next Style/StringHashKeys
    {
      'url' => cited['url'],
      'title' => cited['title'] || URI.parse(cited['url']).host,
    }
  end

  # Numbered lines last: a line following a number can read as nested
  # under it, so numbers close the card.
  def note_lines(sources)
    plain, numbered = sources.partition { |source| source['n'].blank? }
    lines = (plain + numbered).map { |source| note_line(source) }
    lines << tag.span('none — from model knowledge', class: 'c-note-line') if sources.empty?
    lines
  end

  # The margin-note card itself: the note number, then one line per
  # source — marker, title link, go-deeper — or the "none" line when the
  # answer drew on model knowledge alone. Byte-shape twin of the stream
  # reader's fillNote.
  def note_card(exchange)
    answer = exchange[:answer]
    return '' unless answer

    tag.div class: 'c-note' do
      num = tag.b(format('%02d', exchange[:note]), class: 'c-note-num')
      inner = safe_join(note_lines(turn_sources(answer)))
      safe_join([num, inner])
    end
  end

  def note_line(source)
    title = link_to(source['title'] || source['url'], source['url'], target: '_blank', rel: 'noopener')
    deeper = link_to(
      'go deeper',
      '#',
      data: { title: source['title'], url: source['url'] },
      data_action: 'stream-reader#goDeeper',
      class: 'go-deeper',
    )
    lead = source['n'] ? safe_join([tag.em(source['n']), ' · ']) : ''
    tag.span(safe_join([lead, title, ' ', deeper]), class: 'c-note-line')
  end
end
