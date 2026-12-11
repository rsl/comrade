# The provenance half of the transcript render: the model's "Sources:"
# footer, the inline [n] markers it keys, the margin-note card they fill,
# and the tool chips that record what comrade did to earn the answer.
# Split from ConversationsHelper on the module-length gate —
# the twins in stream_reader_controller.js mirror these methods.
module SourcesHelper
  include CiteSup
  include NoteCard
  # The quiet chip text for a tool row: what comrade did, in prose, with
  # the variable part emphasized. Byte-shape twin of the stream reader's
  # toolChip.
  def tool_note(tool)
    label, value = tool_note_parts(tool)
    safe_join([label, ' ', tag.em(value)])
  end

  def tool_note_parts(tool)
    args = tool.tool_payload['arguments']
    case tool.tool_name
    when 'web_search' then ['searched for:', args['query']]
    when 'image_search' then ['searched images for:', args['query']]
    when 'read_image' then ['read image:', args['key']]
    else ['fetched:', args['url']]
    end
  end

  # Answer paragraphs, markdown-rendered. Inline [n] markers that resolve
  # render as superscripts tied to the turn's margin note card (slice 2):
  # each resolved marker becomes a sentinel pair before the markdown
  # render — positions survive Commonmarker exactly, and model text can't
  # contain the private-use sentinels — then the rendered HTML swaps the
  # sentinels for the sup markup. Unresolved markers stay literal, as
  # before. Paragraph text is markdown — the model writes markdown —
  # rendered by commonmarker. Raw HTML in the source is escaped by
  # default (no :unsafe), so model output can only produce markdown
  # constructs, never live markup.
  def cited_paragraphs(message)
    citations = message.citations || []
    body, footer_urls = footer_map(message.content)
    marker_urls, = resolution_map(footer_urls, citations)
    safe_join(
      body.split(/\n\n+/).reject(&:blank?).map { |paragraph| cited_paragraph(paragraph, marker_urls) },
    )
  end

  # One paragraph, markdown-rendered: the resolved markers stripped to
  # sentinels, the render, the sentinel swap.
  def cited_paragraph(paragraph, marker_urls)
    plain = strip_resolved_markers(paragraph, marker_urls)
    block = Commonmarker.to_html(sans_marker_ranges(sans_sup_tags(plain))).strip
    # rubocop:disable-next Rails/OutputSafety
    cite_sup_html(block).html_safe
  end

  # The map paragraphs resolve [n] against, plus whether a declared
  # footer produced it. The model's footer wins when it exists: its
  # numbering is the model's own declaration, even a partial one. When
  # the footer was skipped — the fast lane's habit on ~1 answer in 4 —
  # the wire numbering is the ground truth: citations persist in wire
  # order (reply.rb), so [n] is citations[n-1].
  def resolution_map(footer_urls, citations)
    return [footer_urls, true] if footer_urls.present?

    [positional_map(citations), false]
  end

  # The wire's [n]→source map, from citations stored in wire order: [n]
  # numbered the tool results this turn streamed, and the citation list
  # records them one for one. A marker past the list (the model invented
  # a number, or an old row's pre-dedupe numbering) resolves to nothing
  # and strips bare, as before.
  def positional_map(citations)
    citations.each_with_index.to_h { |citation, index| [index + 1, citation] }
  end

  # Strips the [n] markers that resolve through the map — the whitespace
  # before a marker goes with it, so "word [3]." renders "word.", never
  # "word .". A resolved marker becomes the sentinel pair that survives
  # the markdown render (CiteSup swaps it for the sup markup).
  # Unresolvable markers stay literal. Byte-shape twin of the marker pass
  # in the stream reader's renderCitations.
  def strip_resolved_markers(paragraph, marker_urls)
    paragraph.gsub(/\s*\[(\d+)\]/) do
      if marker_urls.key?(Regexp.last_match(1).to_i)
        "#{ CITE_OPEN }#{ Regexp.last_match(1) }#{ CITE_CLOSE }"
      else
        Regexp.last_match(0)
      end
    end
  end

  # Range-shaped citation markers ("[1–5]", "[1]–[3]") resolve to no
  # single source, so they'd survive the [n] strip as literal text.
  # The whitespace before the range goes with it — same rule as the
  # [n] strip in strip_resolved_markers ("word [1–5]." renders "word.").
  # Mirrors sansRangeMarkers in stream_reader_controller.js.
  def sans_marker_ranges(text)
    text.gsub(/\s*\[\d+\]\s*[–—-]\s*(?:\[\d+\]|\d+)|\s*\[\d+\s*[–—-]\s*\d+\]/, '')
  end

  # Splits the model's trailing "Sources:" footer off the answer and
  # returns the body plus a { marker number => { url:, title: } } map —
  # the model writes titles into the footer, and they beat bare hosts
  # when the cited url isn't in the canonical citations list.
  def footer_map(content)
    map = {}
    body = content.to_s.sub(/\n?Sources?:\n((?:\s*\[\d+\][^\n]*\n?)+)\s*\z/) do
      parse_footer_lines(Regexp.last_match(1), map)
      "\n"
    end
    [body, map]
  end

  def parse_footer_lines(footer_block, map)
    footer_block.each_line do |line|
      number, text = line.match(/^\s*\[(\d+)\]\s*(.+)$/)&.captures
      next unless number && (url = text&.match(%r{https?://\S+})&.to_s)

      # jsonb row data — string keys are the storage contract.
      title = text.sub(url, '').strip.sub(/[—–-]\s*\z/, '').strip
      # rubocop:disable-next Style/StringHashKeys
      map[number.to_i] = { 'url' => url, 'title' => title.presence }
    end
  end
end
