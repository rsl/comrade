# The citation superscript layer (slice 2): resolved [n] markers ride a
# sentinel pair through the markdown render — private-use codepoints
# model text will never carry — then swap for the sup markup after it.
# The sup's click flashes the matching note-card line (flashCite in the
# stream reader); the card sits beside the answer, so the affordance is
# a pulse, never a scroll. Included by SourcesHelper; the stream
# reader's citeSupHtml is the byte twin.
module CiteSup
  extend ActiveSupport::Concern

  CITE_OPEN = "\uE000"
  CITE_CLOSE = "\uE001"

  # The model sometimes copies the interface's superscript markup into
  # its own text; it renders as escaped noise, so it goes.
  def sans_sup_tags(text)
    text.gsub(%r{</?sup[^>]*>}, '')
  end

  def cite_sup_html(block)
    block.gsub(/#{ CITE_OPEN }(\d+)#{ CITE_CLOSE }/) do
      number = Regexp.last_match(1)
      # Assembled raw, not via tag.sup: the data-action's `>` must stay
      # unescaped — the stream reader's citeSupHtml is the byte twin.
      open = '<sup class="c-cite" data-action="click->stream-reader#flashCite"'
      "#{ open } data-cite-n=\"#{ number }\">#{ number }</sup>"
    end
  end
end
